# frozen_string_literal: true

require_relative "lib/runtime_analysis/version"

REPOSITORY = "https://github.com/runtime-analysis/runtime_analysis"

Gem::Specification.new do |spec|
  spec.name = "runtime_analysis"
  spec.version = RuntimeAnalysis::VERSION
  spec.authors = ["Runtime Analysis"]
  spec.email = ["hello@runtimeanalyz.ing"]

  spec.summary = "Runtime analysis for Ruby: records what actually executes as a call graph."
  spec.description = "Captures real Ruby execution -- callers, callees and types -- to analyse how code runs."
  spec.homepage = "https://www.runtimeanalyz.ing"
  spec.license = "LicenseRef-PolyForm-Shield-1.0.0"
  spec.required_ruby_version = ">= 3.2.0"

  spec.metadata["allowed_push_host"] = "https://rubygems.org"
  spec.metadata["rubygems_mfa_required"] = "true"
  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = REPOSITORY
  spec.metadata["changelog_uri"] = "#{REPOSITORY}/blob/main/CHANGELOG.md"
  spec.metadata["bug_tracker_uri"] = "#{REPOSITORY}/issues"

  spec.files = IO.popen(%w[git ls-files -z], chdir: __dir__, err: IO::NULL) do |ls|
    ls.readlines("\x0", chomp: true).select do |f|
      (f.start_with?("lib/", "ext/", "examples/trackers/", "editor/nvim/") && !f.end_with?("_spec.rb")) ||
        %w[LICENSE.txt README.md CHANGELOG.md].include?(f)
    end
  end
  spec.require_paths = ["lib"]
  spec.extensions = ["ext/runtime_analysis/extconf.rb"]

  spec.add_dependency "prism", ">= 1.3"
end
