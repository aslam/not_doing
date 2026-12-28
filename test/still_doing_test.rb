# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "tmpdir"
require_relative "../lib/still_doing"

class StillDoingTest < Minitest::Test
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

      _, findings = StillDoing.scan(root)
      assert_equal %w[marginalia request_store sentry-raven sidekiq], findings.map { |f| f["gem"] }.sort
      store = findings.find { |f| f["gem"] == "request_store" }
      assert_equal [3, 2], [store["uses"], store["files"]]
      assert_equal %w[app/models/a.rb:1 app/models/a.rb:2 app/models/b.rb:1], store["locations"]

      report = StillDoing.report(root)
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
      File.write(File.join(root, "app/a.rb"), "  # RequestStore.store is per request\n" + "RequestStore.store\n" * 6)

      report = StillDoing.report(root)
      assert_match(/the gem \+ 6 uses in 1 file\n/, report) # the comment isn't a use
      assert_match(%r{app/a\.rb:6\n {18}\.\.\. and 1 more line \(--format markdown lists all\)\n}, report)
      refute_match(/a\.rb:[17]\n/, report)
    end
  end

  def test_markdown_lists_every_location
    Dir.mktmpdir do |root|
      File.write(File.join(root, "Gemfile.lock"), LOCKFILE)
      FileUtils.mkdir_p(File.join(root, "app"))
      File.write(File.join(root, "app/a.rb"), "RequestStore.store\n" * 7)

      md = StillDoing.report(root, format: "markdown")
      assert_match(/\A# still_doing: Rails 5\.2\.8/, md)
      assert_match(/## Rails 5\.2\.8 already does this.*### request_store → .*\n\n- \*\*You maintain:\*\* the gem \+ 7 uses in 1 file\n/m, md)
      assert_match(/## Dead upstream.*## After upgrading to Rails 7\.0.*## Options, your call/m, md)
      assert_includes md, "- **Where:**\n  - `app/a.rb:1`\n"
      assert_includes md, "  - `app/a.rb:7`\n"
    end
  end

  # A line each usage regex must match, keyed by gem or name.
  DELAYED_JOB = ["user.delay.send_welcome_email", "Notifier.delay(run_at: 5.minutes.from_now).signup(user)",
                 "handle_asynchronously :send_mail", "Delayed::Job.enqueue(job)"].freeze
  HITS = {
    "has_secure_token" => ["has_secure_token :auth_token"],
    "settingslogic" => ["class Settings < Settingslogic", "params[:page_size] ||= Settings.default_page_size"],
    "database_cleaner" => ["DatabaseCleaner.strategy = :truncation"],
    "database_cleaner-active_record" => ["DatabaseCleaner[:active_record].strategy = :transaction"],
    "test_after_commit" => ["TestAfterCommit.enabled = true"],
    "timecop" => ["Timecop.freeze(Time.zone.local(2024, 1, 1))", "Timecop.travel(1.day.from_now) { run }"],
    "request_store" => ["RequestStore.store[:user] = user"],
    "paperclip" => ["has_attached_file :avatar", "validates_attachment_content_type :avatar, content_type: /image/"],
    "delayed_paperclip" => ["process_in_background :avatar"],
    "carrierwave" => ["mount_uploader :avatar, AvatarUploader", "mount_uploaders :photos, PhotoUploader"],
    "redis-rails" => ['config.cache_store = :redis_store, ENV["REDIS_URL"]'],
    "virtus" => ["include Virtus.model"],
    "active_record_replica" => ["ActiveRecordReplica.read_from_primary { order.reload }"],
    "ar-octopus" => ["Octopus.using(:shard1) { User.create!(name: name) }", "User.using(:replica).find(id)"],
    "activerecord-import" => ["Book.import columns, values, validate: false", "User.import(users)", "Tag.import! tags"],
    "attr_encrypted" => ["attr_encrypted :ssn, key: ENCRYPTION_KEY"],
    "marginalia" => ["Marginalia::Comment.components = [:controller, :action]"],
    "strip_attributes" => ["strip_attributes only: :name"],
    "auto_strip_attributes" => ["auto_strip_attributes :name, squish: true"],
    "sidekiq" => ["include Sidekiq::Worker", "include Sidekiq::Job", "HardWorker.perform_async(id)", "HardWorker.perform_in(5.minutes, id)"],
    "sidekiq-unique-jobs" => ["sidekiq_options lock: :until_executed", "sidekiq_options queue: :low, unique: :until_executed"],
    "delayed_job" => DELAYED_JOB,
    "delayed_job_active_record" => DELAYED_JOB,
    "resque" => ["Resque.enqueue(Archive, id)"],
    "rack-attack" => ['Rack::Attack.throttle("req/ip", limit: 300, period: 5.minutes)'],
    "devise" => ["devise :database_authenticatable, :recoverable", "before_action :authenticate_user!"],
    "factory_girl" => ["FactoryGirl.create(:user)"],
    "factory_girl_rails" => ["FactoryGirl.create(:user)"],
    "sentry-raven" => ["Raven.capture_exception(e)"],
    "mimemagic" => ["MimeMagic.by_magic(file)"],
    "poltergeist" => ["Capybara.javascript_driver = :poltergeist"],
    "capybara-webkit" => ["Capybara.javascript_driver = :webkit"],
    "webdrivers" => ['Webdrivers::Chromedriver.required_version = "114.0"'],
    "before_validation strip or downcase" => ["before_validation { self.email = email.strip.downcase }", "before_validation :strip_whitespace"],
    "token set from SecureRandom" => ["self.token ||= SecureRandom.hex(32)", "self.invitation_token = SecureRandom.urlsafe_base64"],
    "custom health-check route" => ['get "health", to: "health#show"', "  get '/healthz' => 'status#ok'"]
  }.freeze

  # Lines a broad regex must not match, most of them found in real apps.
  DELAYED_JOB_MISSES = ["self.delay ||= 0", "r.delay == 2", "$('#flash').delay(3000).fadeOut()"].freeze
  NEAR_MISSES = {
    "settingslogic" => ['redirect_to root_path, alert: "Delete your account from Settings.")', "UserSettings.find(id)"],
    "redis-rails" => ["config.cache_store = :redis_cache_store"],
    "ar-octopus" => ["def self.using(file, name, content_type)"],
    "activerecord-import" => ["def self.import(yml)", "errors.import(error, attribute: :name)"],
    "strip_attributes" => ["auto_strip_attributes :name"],
    "sidekiq" => ["perform_increment!(key)"],
    "sidekiq-unique-jobs" => ["sidekiq_options queue: :critical, retry: 3"],
    "delayed_job" => DELAYED_JOB_MISSES,
    "delayed_job_active_record" => DELAYED_JOB_MISSES,
    "before_validation strip or downcase" => ["before_validation :strip_tags_from_body", "before_validation :set_defaults"],
    "delayed_paperclip" => ["def perform_cancel(process_in_background = false)", "process_in_background ? Worker.perform_in(1.minute, id) : cancel"],
    "token set from SecureRandom" => ["token = SecureRandom.hex(32)", "self.secret = SecureRandom.hex"],
    "custom health-check route" => ['get "up" => "rails/health#show"', 'get "health_insurance", to: "plans#index"']
  }.freeze

  def test_usage_regexes_match_hits_and_skip_near_misses
    with_usage = StillDoing::RULES.select { |r| r["usage"] }.map { |r| r["gem"] || r["name"] }
    assert_equal with_usage.sort, HITS.keys.sort, "every usage regex needs a hit"
    assert_empty NEAR_MISSES.keys - with_usage
    assert_empty StillDoing::RULES.select { |r| r["name"] }.map { |r| r["name"] } - NEAR_MISSES.keys, "code rules need a near miss"
    StillDoing::RULES.select { |r| r["usage"] }.each do |r|
      id = r["gem"] || r["name"]
      re = Regexp.new(r["usage"])
      HITS[id].each { |line| assert_match re, line, id }
      NEAR_MISSES.fetch(id, []).each { |line| refute_match re, line, id }
    end
  end

  def test_code_rules_report_only_where_the_code_is
    Dir.mktmpdir do |root|
      File.write(File.join(root, "Gemfile.lock"), LOCKFILE)
      FileUtils.mkdir_p(File.join(root, "app/models"))
      File.write(File.join(root, "app/models/invite.rb"), "def set_token\n  self.token = SecureRandom.hex\nend\n")

      _, findings = StillDoing.scan(root)
      assert_equal ["token set from SecureRandom"], findings.map { |f| f["name"] }.compact
      report = StillDoing.report(root)
      assert_match(/already replaces 1 gem and 1 hand-rolled pattern here\./, report)
      assert_match(/token set from SecureRandom → has_secure_token \(Rails 5\.0\)\n    You maintain: 1 use in 1 file\n/, report)
      assert_match(%r{    Source:       https://api\.rubyonrails\.org/v5\.0/classes/ActiveRecord/SecureToken/ClassMethods\.html\n}, report)
    end
  end

  # Issue #18: the token is virtual and only its digest is stored, which has_secure_token can't do.
  def test_skips_files_matching_the_rules_excuse
    Dir.mktmpdir do |root|
      File.write(File.join(root, "Gemfile.lock"), LOCKFILE)
      FileUtils.mkdir_p(File.join(root, "app/models"))
      FileUtils.mkdir_p(File.join(root, "config"))
      File.write(File.join(root, "app/models/session.rb"), <<~RUBY)
        class Session < ApplicationRecord
          attr_accessor :token
          before_create :generate_token

          def generate_token
            self.token = SecureRandom.base58(32)
            self.token_digest = Digest::SHA256.hexdigest(token)
          end
        end
      RUBY
      File.write(File.join(root, "config/routes.rb"), <<~RUBY)
        Rails.application.routes.draw do
          get "up" => "rails/health#show", as: :rails_health_check
          get "health" => "health#show"
        end
      RUBY

      _, findings = StillDoing.scan(root)
      assert_empty findings.map { |f| f["name"] }.compact
    end
  end

  def test_searches_only_the_rules_paths
    Dir.mktmpdir do |root|
      File.write(File.join(root, "Gemfile.lock"), LOCKFILE)
      FileUtils.mkdir_p(File.join(root, "lib/api"))
      FileUtils.mkdir_p(File.join(root, "config/routes"))
      File.write(File.join(root, "lib/api/conan.rb"), "get 'ping' do\n  header 'X-Conan', 'x'\nend\n") # GitLab's package API
      File.write(File.join(root, "config/routes/admin.rb"), "get 'healthz' => 'status#ok'\n")

      _, findings = StillDoing.scan(root)
      assert_equal ["config/routes/admin.rb:1"], findings.find { |f| f["name"] == "custom health-check route" }["locations"]
    end
  end

  def test_skips_gems_only_in_the_rules_groups
    gemfile = <<~RUBY
      gem "railties"
      group :development, :test do
        gem "dotenv-rails"
        if ENV["CI"]
          gem "debug"
        end
      end
      gem "dotenv", groups: [:development, :test]
      gem "sidekiq"
    RUBY
    Dir.mktmpdir do |root|
      File.write(File.join(root, "Gemfile.lock"), LOCKFILE.sub("  sidekiq\n", "  sidekiq\n  dotenv\n  dotenv-rails\n"))
      File.write(File.join(root, "Gemfile"), gemfile)
      assert_equal %w[development test], StillDoing.gemfile_groups(root)["dotenv-rails"]
      assert_equal ["default"], StillDoing.gemfile_groups(root)["sidekiq"] # the group block closed at its own end
      refute_includes StillDoing.scan(root).last.map { |f| f["gem"] }, "dotenv-rails"
      refute_includes StillDoing.scan(root).last.map { |f| f["gem"] }, "dotenv"

      File.write(File.join(root, "Gemfile"), gemfile + "gem \"dotenv-rails\"\n") # also loaded in production
      assert_includes StillDoing.scan(root).last.map { |f| f["gem"] }, "dotenv-rails"

      File.delete(File.join(root, "Gemfile")) # no Gemfile: flag as before
      assert_includes StillDoing.scan(root).last.map { |f| f["gem"] }, "dotenv"
    end
  end

  def test_headline_says_more_only_after_other_counts
    assert_equal "2 are trade-offs for the team to weigh.", StillDoing.headline(nil, [], [], [], [{}, {}])
  end

  def test_empty_headline_claims_only_what_was_checked
    assert_equal "Nothing found. None of the #{StillDoing::RULES.size} rules matched.", StillDoing.headline(nil, [], [], [], [])
  end

  def test_runs_inside_an_app_bundled_with_bundler_1
    Dir.mktmpdir do |root|
      File.write(File.join(root, "Gemfile"), "source \"https://rubygems.org\"\n")
      File.write(File.join(root, "Gemfile.lock"), "#{LOCKFILE}\nBUNDLED WITH\n   1.17.3\n")
      out, err, status = Bundler.with_unbundled_env do # as if run outside bundle exec
        Open3.capture3(RbConfig.ruby, File.expand_path("../exe/still-doing", __dir__), chdir: root)
      end

      assert status.success?, err
      assert_match(/Rails 5\.2\.8/, out)
    end
  end

  def test_runs_from_outside_an_app_with_a_path_gem
    Dir.mktmpdir do |root|
      Dir.mktmpdir do |elsewhere| # no Gemfile here or above
        File.write(File.join(root, "Gemfile"), "source \"https://rubygems.org\"\n")
        File.write(File.join(root, "Gemfile.lock"), "PATH\n  remote: gems/local\n  specs:\n    local (0.1.0)\n\n#{LOCKFILE}  local!\n")
        out, err, status = Bundler.with_unbundled_env do
          Open3.capture3(RbConfig.ruby, File.expand_path("../exe/still-doing", __dir__), root, chdir: elsewhere)
        end

        assert status.success?, err
        assert_match(/Rails 5\.2\.8/, out)
      end
    end
  end

  def test_refuses_an_app_without_rails
    Dir.mktmpdir do |root|
      File.write(File.join(root, "Gemfile.lock"), LOCKFILE.gsub(/^ +railties.*\n/, ""))
      out, err, status = Open3.capture3(RbConfig.ruby, File.expand_path("../exe/still-doing", __dir__), root)

      refute status.success?
      assert_empty out
      assert_match(/still-doing reads Rails apps: no railties in .*Gemfile\.lock\./, err)
    end
  end

  def test_rules_are_complete
    StillDoing::RULES.each do |r|
      assert r.values_at("replacement", "effort", "how").all?, r.inspect
      assert_match %r{\Ahttps://\S+\z}, r["source"].to_s, "source: #{r["gem"] || r["name"]}"
      assert r["gem"].nil? ^ r["name"].nil?, "gem or name: #{r.inspect}"
      assert r["usage"], "code rules need usage: #{r["name"]}" if r["name"]
      assert_includes %w[drop-in dead alternative], r["kind"], r["gem"]
      Regexp.new(r["usage"]) if r["usage"]
      Regexp.new(r["skip_files_matching"]) if r["skip_files_matching"]
      assert r["skip_if_only_in"].all?(String), r["gem"] if r["skip_if_only_in"]
      assert r["paths"].all?(String), r["name"] if r["paths"]
      Gem::Version.new(r["since"]) if r["since"]
    end
  end
end
