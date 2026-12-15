# frozen_string_literal: true

# Run from inside an app, RubyGems would load the Bundler its lockfile was BUNDLED WITH;
# Bundler 1.x crashes on Ruby 3.2+ (String#untaint is gone).
begin
  gem "bundler", ">= 2"
rescue Gem::LoadError
  # Older RubyGems allow only the lockfile's Bundler major. Bundler 1.x still works on Ruby < 3.2.
end
require "bundler"
require "yaml"

# Lists what a Rails app still maintains that Rails, or a better-maintained gem, now does for it.
module NotDoing
  VERSION = "0.1.0"
  RULES = YAML.safe_load(File.read(File.expand_path("../data/rules.yml", __dir__)))
  WHERE_LIMIT = 5 # locations shown per finding in the text report
  SOURCES = "{app,lib,config,db,spec,test}/**/*.{rb,erb,rake,haml,slim}"

  module_function

  # Returns [rails_version or nil, findings], each finding a rule hash plus "uses", "files" and "locations" ("path:line").
  def scan(root)
    # A PATH source (a gem vendored in the app) resolves against Bundler.root, found from the current directory.
    lockfile = Dir.chdir(root) { Bundler::LockfileParser.new(File.read("Gemfile.lock")) }
    rails = lockfile.specs.find { |s| s.name == "railties" }&.version
    gems = lockfile.dependencies.keys
    sources = Dir.glob(SOURCES, base: root).sort.map { |f| [f, File.read(File.join(root, f), encoding: "UTF-8").scrub] }

    findings = RULES.select { |r| r["gem"].nil? || gems.include?(r["gem"]) }.map do |rule|
      usage = rule["usage"] && Regexp.new(rule["usage"])
      uses = 0
      locations = []
      sources.each do |path, src|
        ruby = path.end_with?(".rb", ".rake") # in HAML and Slim a leading # is markup
        src.each_line.with_index(1) do |line, n|
          next if ruby && line.lstrip.start_with?("#") # a comment mentioning a gem isn't a use of it

          hits = line.scan(usage).size
          next if hits.zero?

          uses += hits
          locations << "#{path}:#{n}"
        end
      end if usage
      rule.merge("uses" => uses, "files" => locations.map { |l| l[/.*(?=:)/] }.uniq.size, "locations" => locations)
    end.reject { |f| f["gem"].nil? && f["uses"].zero? } # code rules only count where the code is
    [rails, findings]
  end

  def report(root, format: "text")
    md = format == "markdown"
    rails, findings = scan(root)
    by_kind = findings.group_by { |f| f["kind"] }
    now, later = by_kind.fetch("drop-in", []).partition { |f| !needs_upgrade?(f, rails) }
    dead = by_kind.fetch("dead", [])
    options = by_kind.fetch("alternative", [])

    out = ["#{"# " if md}not_doing: Rails #{rails} at #{File.expand_path(root)}", ""]
    out << headline(rails, now, dead, later, options) << ""
    section(out, rails, "Rails #{rails} already does this, no upgrade needed", now, md)
    section(out, rails, "Dead upstream, has to go either way", dead, md)
    later.group_by { |f| f["since"] }.sort_by { |v, _| Gem::Version.new(v) }.each do |version, group|
      section(out, rails, "After upgrading to Rails #{version}", group, md)
    end
    section(out, rails, "Options, your call", options, md)
    out.join("\n").rstrip
  end

  def headline(rails, now, dead, later, options)
    return "Nothing found. This app isn't maintaining anything Rails or a newer gem does for it." if [now, dead, later, options].all?(&:empty?)

    lines = []
    lines << "Rails #{rails} already replaces #{things(now)} here." if now.any?
    lines << "#{count(dead.size, "gem")} #{dead.size == 1 ? "is" : "are"} dead upstream." if dead.any?
    lines << "Upgrading Rails replaces #{things(later)}." if later.any?
    lines << "#{options.size}#{" more" if lines.any?} #{options.size == 1 ? "is a trade-off" : "are trade-offs"} for the team to weigh." if options.any?
    lines.join(" ")
  end

  def count(n, word)
    "#{n} #{word}#{"s" unless n == 1}"
  end

  def things(findings)
    gems, code = findings.partition { |f| f["gem"] }
    [(count(gems.size, "gem") if gems.any?), (count(code.size, "hand-rolled pattern") if code.any?)].compact.join(" and ")
  end

  def needs_upgrade?(finding, rails)
    finding["since"] && rails < Gem::Version.new(finding["since"])
  end

  def section(out, rails, title, findings, md)
    return if findings.empty?

    out << (md ? "## #{title}\n" : title)
    findings.each do |f|
      version = " (#{"needs " if needs_upgrade?(f, rails)}Rails #{f["since"]})" if f["since"]
      fields = [
        ["You maintain", [("the gem" if f["gem"]), ("#{count(f["uses"], "use")} in #{count(f["files"], "file")}" if f["uses"].positive?)].compact.join(" + ")],
        ["Removes", f["removes"]],
        ["Effort", "#{f["effort"]}. #{f["how"]}"],
        ["Caveat", f["caveat"]],
        ["Source", f["source"]]
      ].select(&:last)
      md ? markdown_finding(out, f, version, fields) : text_finding(out, f, version, fields)
    end
    out << "" unless md # each markdown finding already ends with a blank line
  end

  def text_finding(out, f, version, fields)
    out << "  #{f["gem"] || f["name"]} → #{f["replacement"]}#{version}"
    fields.each { |label, value| out << "    #{"#{label}:".ljust(14)}#{value}" }
    f["locations"].first(WHERE_LIMIT).each_with_index { |l, i| out << "    #{(i.zero? ? "Where:" : "").ljust(14)}#{l}" }
    out << "                  ... and #{count(f["locations"].size - WHERE_LIMIT, "more line")} (--format markdown lists all)" if f["locations"].size > WHERE_LIMIT
  end

  # Every location, so the list can go straight into an issue or to whoever does the removal.
  def markdown_finding(out, f, version, fields)
    out << "### #{f["gem"] || f["name"]} → #{f["replacement"]}#{version}" << ""
    fields.each { |label, value| out << "- **#{label}:** #{value}" }
    out << "- **Where:**" if f["locations"].any?
    f["locations"].each { |l| out << "  - `#{l}`" }
    out << ""
  end
end
