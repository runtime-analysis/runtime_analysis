# frozen_string_literal: true

require_relative "coverage/start" if ENV["COVERAGE"]
require_relative "support/testing_build"
require "runtime_analysis"
require_relative "support/declared_types"
require_relative "support/opcodes"
require_relative "support/recorded_fixture"
require_relative "support/recorded_values"
require_relative "support/shown_hints"
require_relative "support/spec_framework"
require_relative "support/stubbed_project"

LOADED_BY_RSPEC_AT_A_FIRST_FAILURE = %w[
  ripper
  rspec/support/source
  rspec/support/source/node
  rspec/support/source/token
  rspec/core/formatters/snippet_extractor
  rspec/core/formatters/syntax_highlighter
].freeze
LOADED_BY_RSPEC_AT_A_FIRST_FAILURE.each { |feature| require feature }

Thread.abort_on_exception = true

module RuntimeAnalysis
  Failsafe.strict = true

  module Native
    RSpec.configure { |config| config.include TestingBuild }
  end

  RSpec.configure do |config|
    config.example_status_persistence_file_path = ".rspec_status"

    config.disable_monkey_patching!

    config.expect_with :rspec do |c|
      c.syntax = :expect
    end

    config.filter_run_excluding(:stress) unless ENV["STRESS"]

    config.filter_run_excluding(:extension) unless Native.loaded?

    config.filter_run_excluding(:no_extension) if Native.loaded?

    config.filter_run_excluding(:rails) unless Host.const_defined?(:Railtie)

    config.filter_run_excluding(:golden) unless ENV["RA_PRO"]

    config.exclusion_filter.rules.each_key do |cannot_pass_here|
      config.define_derived_metadata(cannot_pass_here => true) { |metadata| metadata[:mutant] = false }
    end
  end
end
