# frozen_string_literal: true

# no-unit-test: asserted through configuration_spec.rb, which reads a run's label and probe from a configuration.

module RuntimeAnalysis
  module Trace
    class Configuration
      module PerRun
        LABEL = "RUNTIME_ANALYSIS_LABEL"
        PROBE = "RUNTIME_ANALYSIS_PROBE"

        attr_writer :label, :probe

        def label
          @label || ENV.fetch(LABEL, nil)
        end

        def probe
          @probe || named(ENV.fetch(PROBE, ""))
        end

        private

        def named(list)
          methods = list.split(",").map(&:strip).reject(&:empty?)
          methods unless methods.empty?
        end
      end
    end
  end
end
