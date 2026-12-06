# frozen_string_literal: true

# no-unit-test: asserted through trace_spec.rb and fast_path_spec.rb, which start and stop the tracer.

module RuntimeAnalysis
  module Trace
    module Mechanism
      module NativeSync
        private

        if Native.loaded?
          WRAPPER = Native.wrapper

          def start_wrapper(tier)
            gate = @recorder.novelty
            ours = gate.nil? || gate.instance_of?(Novelty)
            WRAPPER.start(tier, (gate if ours), ours, !hold.nil?)
          end

          def stop_wrapper = WRAPPER.stop
        else
          def start_wrapper(_tier) = nil
          def stop_wrapper = nil
        end
      end
    end
  end
end
