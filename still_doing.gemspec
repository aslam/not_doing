# frozen_string_literal: true

require_relative "lib/still_doing"

Gem::Specification.new do |spec|
  spec.name = "still_doing"
  spec.version = StillDoing::VERSION
  spec.authors = ["Syed Aslam"]
  spec.email = ["aslam.maqsood@gmail.com"]

  spec.summary = "Look at all the things your Rails app doesn't need to do anymore."
  spec.description = "Reads a Rails app's Gemfile.lock and source, and lists the gems and code it still " \
                     "maintains that Rails, or a better-maintained gem, now does for it, with the cost of moving."
  spec.homepage = "https://github.com/aslam/still_doing"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 2.7.0"

  spec.files = Dir["lib/**/*", "data/**/*", "exe/*", "README.md", "LICENSE.txt"]
  spec.bindir = "exe"
  spec.executables = ["still-doing"]
  spec.require_paths = ["lib"]

  spec.add_dependency "bundler", ">= 2"
end
