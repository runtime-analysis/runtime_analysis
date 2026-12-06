# frozen_string_literal: true

# no-unit-test: asserted through trace_spec.rb, which starts the tracer from a configuration.

module RuntimeAnalysis
  module Trace
    class Configuration
      module Capturing
        def capture(logger)
          Capture.new(novelty: (Novelty.new if adaptive), tier: tier, builders: class_builders, mechanism: mechanism,
                      hold: hold(logger), probe: probe, seen: Recording.seen(self),
                      ivars: record_ivars ? true : false)
        end

        def called_names(inclusion)
          return nil unless inclusion.gems?

          Installer.called_names(included.map { |directory| File.expand_path(directory) })
        end

        private

        def hold(logger)
          return nil unless errors_only

          Failsafe.attempt { NilOrigin.configure(self) }
          Hold.new(logger: logger, signal: error_signal, warn_untold: true)
        end
      end
    end
  end
end
