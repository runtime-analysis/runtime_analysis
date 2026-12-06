# frozen_string_literal: true

module RuntimeAnalysis
  module SpecFramework
    module_function

    def configuration = RSpec::Core::Configuration

    def running_example = RSpec::Core::Example::Procsy

    def null_reporter = RSpec::Core::NullReporter

    def forget_stubs_on(object) = RSpec::Mocks.space.proxy_for(object).reset
  end
end
