# frozen_string_literal: true

# no-unit-test: asserted through fast_path_spec.rb, which records each scenario through Ruby and
# through the wrapper and compares what was written.

require "runtime_analysis/trace/recorder"

module RuntimeAnalysis
  module Trace
    module Mechanism
      module NativeAsks
        CLASS_NAMES = Recorder.class_names

        def class_id(handle, value)
          Failsafe.attempt { @recorder.logger.name_id(handle, CLASS_NAMES.of_value(value)) }
        end

        def keyword_id(handle, name)
          Failsafe.attempt { @recorder.logger.name_id(handle, name.to_s) }
        end

        def record_outcome(token, error, result)
          @recorder.outcome(token, error, result)
        end

        def raised_in(receiver, error)
          Failsafe.attempt { hold&.keep_alive(receiver, error) }
        end

        def tree_ended(error)
          Failsafe.attempt { @recorder.hold&.tree_ended(State.current, error) }
        end
      end
    end
  end
end
