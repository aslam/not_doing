# frozen_string_literal: true

require "bundler"
require "yaml"

# Lists what a Rails app still maintains that Rails, or a better-maintained gem, now does for it.
module NotDoing
  VERSION = "0.1.0"
  RULES = YAML.safe_load(File.read(File.expand_path("../data/rules.yml", __dir__)))
  SOURCES = "{app,lib,config,db,spec,test}/**/*.{rb,erb,rake,haml,slim}"

  module_function

  # Returns [rails_version or nil, findings], each finding a rule hash plus "uses" and "files".
  def scan(root)
    lockfile = Bundler::LockfileParser.new(File.read(File.join(root, "Gemfile.lock")))
    rails = lockfile.specs.find { |s| s.name == "railties" }&.version
    gems = lockfile.dependencies.keys
    sources = Dir.glob(SOURCES, base: root).map { |f| File.read(File.join(root, f), encoding: "UTF-8").scrub }

    findings = RULES.select { |r| gems.include?(r["gem"]) }.map do |rule|
      counts = rule["usage"] ? sources.map { |src| src.scan(Regexp.new(rule["usage"])).size } : []
      rule.merge("uses" => counts.sum, "files" => counts.count(&:positive?))
    end
    [rails, findings]
  end

  def report(root)
    rails, findings = scan(root)
    framework, successors = findings.partition { |f| f["since"] }
    now, later = framework.partition { |f| rails && rails >= Gem::Version.new(f["since"]) }

    out = ["not_doing: #{rails ? "Rails #{rails}" : "Rails version unknown"} at #{File.expand_path(root)}", ""]
    section(out, "Rails #{rails} already does this, no upgrade needed", now) if rails
    later.group_by { |f| f["since"] }.sort_by { |v, _| Gem::Version.new(v) }.each do |version, group|
      section(out, "After upgrading to Rails #{version}", group)
    end
    section(out, "Better-maintained gem", successors)

    out << (findings.empty? ? "Nothing found. This app isn't maintaining anything Rails or a newer gem does for it." :
      "#{findings.size} gems you could stop maintaining, #{now.size + successors.size} without a Rails upgrade.")
    out.join("\n")
  end

  def section(out, title, findings)
    return if findings.empty?

    out << title
    findings.each do |f|
      out << "  #{f["gem"]} → #{f["replacement"]}#{" (Rails #{f["since"]})" if f["since"]}"
      out << "    You maintain: the gem#{" + #{f["uses"]} uses in #{f["files"]} files" if f["uses"].positive?}"
      out << "    Removes:      #{f["removes"]}" if f["removes"]
      out << "    Effort:       #{f["effort"]}. #{f["how"]}"
      out << "    Caveat:       #{f["caveat"]}" if f["caveat"]
    end
    out << ""
  end
end
