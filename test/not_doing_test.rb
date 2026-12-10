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
        uglifier (4.0.0)

    PLATFORMS
      ruby

    DEPENDENCIES
      marginalia
      railties
      request_store
      sidekiq
      uglifier
  LOCK

  def test_groups_findings_by_when_they_become_available
    Dir.mktmpdir do |root|
      File.write(File.join(root, "Gemfile.lock"), LOCKFILE)
      FileUtils.mkdir_p(File.join(root, "app/models"))
      File.write(File.join(root, "app/models/a.rb"), "RequestStore.store[:a]\nRequestStore.store[:b]\n")
      File.write(File.join(root, "app/models/b.rb"), "RequestStore.store[:c]\n")

      _, findings = NotDoing.scan(root)
      assert_equal %w[marginalia request_store sidekiq uglifier], findings.map { |f| f["gem"] }.sort
      store = findings.find { |f| f["gem"] == "request_store" }
      assert_equal [3, 2], [store["uses"], store["files"]]
      assert_equal %w[app/models/a.rb:1 app/models/a.rb:2 app/models/b.rb:1], store["locations"]

      report = NotDoing.report(root)
      assert_match(/Rails 5\.2\.8 already replaces 1 gem here\. 1 gem is dead upstream\. An upgrade replaces 1 more gem\. 1 more is a trade-off/, report)
      assert_match(/already does this.*request_store.*Dead upstream.*uglifier.*After upgrading to Rails 7\.0.*marginalia.*Options, your call.*sidekiq \S+ Solid Queue.*\(needs Rails 7\.1\)/m, report)
      assert_match(/uses in 2 files\n    Effort: .*\n    Caveat: .*\n    Where:        app\/models\/a\.rb:1\n                  app\/models\/a\.rb:2\n/, report)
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

  def test_headline_says_more_only_after_other_counts
    assert_equal "2 are trade-offs for the team to weigh.", NotDoing.headline(nil, [], [], [], [{}, {}])
  end

  def test_rules_are_complete
    NotDoing::RULES.each do |r|
      assert r.values_at("gem", "replacement", "effort", "how").all?, r.inspect
      assert_includes %w[drop-in dead alternative], r["kind"], r["gem"]
      Regexp.new(r["usage"]) if r["usage"]
      Gem::Version.new(r["since"]) if r["since"]
    end
  end
end
