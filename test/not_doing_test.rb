# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../lib/not_doing"

class NotDoingTest < Minitest::Test
  LOCKFILE = <<~LOCK
    GEM
      remote: https://rubygems.org/
      specs:
        railties (5.2.8)
        marginalia (1.0.0)
        request_store (1.5.0)
        sidekiq (6.0.0)
        redis (4.0.0)
        sentry-raven (3.1.2)

    PLATFORMS
      ruby

    DEPENDENCIES
      marginalia
      railties
      request_store
      sidekiq
      sentry-raven
  LOCK

  def test_groups_findings_by_when_they_become_available
    Dir.mktmpdir do |root|
      File.write(File.join(root, "Gemfile.lock"), LOCKFILE)
      FileUtils.mkdir_p(File.join(root, "app/models"))
      File.write(File.join(root, "app/models/a.rb"), "RequestStore.store[:a]\nRequestStore.store[:b]\n")
      File.write(File.join(root, "app/models/b.rb"), "RequestStore.store[:c]\n")

      _, findings = NotDoing.scan(root)
      assert_equal %w[marginalia request_store sentry-raven sidekiq], findings.map { |f| f["gem"] }.sort
      store = findings.find { |f| f["gem"] == "request_store" }
      assert_equal [3, 2], [store["uses"], store["files"]]
      assert_equal %w[app/models/a.rb:1 app/models/a.rb:2 app/models/b.rb:1], store["locations"]

      report = NotDoing.report(root)
      assert_match(/Rails 5\.2\.8 already replaces 1 gem here\. 1 gem is dead upstream\. Upgrading Rails replaces 1 gem\. 1 more is a trade-off/, report)
      assert_match(/already does this.*request_store.*Dead upstream.*sentry-raven.*After upgrading to Rails 7\.0.*marginalia.*Options, your call.*sidekiq \S+ Solid Queue.*\(needs Rails 7\.1\)/m, report)
      assert_match(/uses in 2 files\n    Effort: .*\n    Caveat: .*\n    Source: .*\n    Where:        app\/models\/a\.rb:1\n                  app\/models\/a\.rb:2\n/, report)
      refute_match(/redis →/, report) # transitive gems are not the app's choice
    end
  end

  def test_caps_locations_in_text_report
    Dir.mktmpdir do |root|
      File.write(File.join(root, "Gemfile.lock"), LOCKFILE)
      FileUtils.mkdir_p(File.join(root, "app"))
      File.write(File.join(root, "app/a.rb"), "RequestStore.store\n" * 7)

      report = NotDoing.report(root)
      assert_match(%r{app/a\.rb:5\n {18}\.\.\. and 2 more lines \(--format markdown lists all\)\n}, report)
      refute_match(/a\.rb:6/, report)
    end
  end

  def test_markdown_lists_every_location
    Dir.mktmpdir do |root|
      File.write(File.join(root, "Gemfile.lock"), LOCKFILE)
      FileUtils.mkdir_p(File.join(root, "app"))
      File.write(File.join(root, "app/a.rb"), "RequestStore.store\n" * 7)

      md = NotDoing.report(root, format: "markdown")
      assert_match(/\A# not_doing: Rails 5\.2\.8/, md)
      assert_match(/## Rails 5\.2\.8 already does this.*### request_store → .*\n\n- \*\*You maintain:\*\* the gem \+ 7 uses in 1 file\n/m, md)
      assert_match(/## Dead upstream.*## After upgrading to Rails 7\.0.*## Options, your call/m, md)
      assert_includes md, "- **Where:**\n  - `app/a.rb:1`\n"
      assert_includes md, "  - `app/a.rb:7`\n"
    end
  end

  CODE_HITS = {
    "before_validation strip or downcase" => ["before_validation { self.email = email.strip.downcase }", "before_validation :strip_whitespace"],
    "token set from SecureRandom" => ["self.token ||= SecureRandom.hex(32)", "self.invitation_token = SecureRandom.urlsafe_base64"],
    "custom health-check route" => ["get \"health\", to: \"health#show\"", "  get \x27/healthz\x27 => \x27status#ok\x27"]
  }.freeze
  CODE_NEAR_MISSES = {
    "before_validation strip or downcase" => ["before_validation :strip_tags_from_body", "before_validation :set_defaults"],
    "token set from SecureRandom" => ["token = SecureRandom.hex(32)", "self.secret = SecureRandom.hex"],
    "custom health-check route" => ["get \"up\" => \"rails/health#show\"", "get \"health_insurance\", to: \"plans#index\""]
  }.freeze

  def test_code_rules_match_hits_and_skip_near_misses
    code_rules = NotDoing::RULES.select { |r| r["name"] }
    assert_equal code_rules.map { |r| r["name"] }.sort, CODE_HITS.keys.sort
    assert_equal CODE_HITS.keys.sort, CODE_NEAR_MISSES.keys.sort
    code_rules.each do |r|
      re = Regexp.new(r["usage"])
      CODE_HITS[r["name"]].each { |line| assert_match re, line, r["name"] }
      CODE_NEAR_MISSES[r["name"]].each { |line| refute_match re, line, r["name"] }
    end
  end

  def test_code_rules_report_only_where_the_code_is
    Dir.mktmpdir do |root|
      File.write(File.join(root, "Gemfile.lock"), LOCKFILE)
      FileUtils.mkdir_p(File.join(root, "app/models"))
      File.write(File.join(root, "app/models/invite.rb"), "def set_token\n  self.token = SecureRandom.hex\nend\n")

      _, findings = NotDoing.scan(root)
      assert_equal ["token set from SecureRandom"], findings.map { |f| f["name"] }.compact
      report = NotDoing.report(root)
      assert_match(/already replaces 1 gem and 1 hand-rolled pattern here\./, report)
      assert_match(/token set from SecureRandom → has_secure_token \(Rails 5\.0\)\n    You maintain: 1 use in 1 file\n/, report)
      assert_match(%r{    Source:       https://api\.rubyonrails\.org/v5\.0/classes/ActiveRecord/SecureToken/ClassMethods\.html\n}, report)
    end
  end

  def test_headline_says_more_only_after_other_counts
    assert_equal "2 are trade-offs for the team to weigh.", NotDoing.headline(nil, [], [], [], [{}, {}])
  end

  def test_rules_are_complete
    NotDoing::RULES.each do |r|
      assert r.values_at("replacement", "effort", "how").all?, r.inspect
      assert_match %r{\Ahttps://\S+\z}, r["source"].to_s, "source: #{r["gem"] || r["name"]}"
      assert r["gem"].nil? ^ r["name"].nil?, "gem or name: #{r.inspect}"
      assert r["usage"], "code rules need usage: #{r["name"]}" if r["name"]
      assert_includes %w[drop-in dead alternative], r["kind"], r["gem"]
      Regexp.new(r["usage"]) if r["usage"]
      Gem::Version.new(r["since"]) if r["since"]
    end
  end
end
