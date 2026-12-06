# frozen_string_literal: true

# no-unit-test: asserted through recorder_spec.rb, which records calls through the recorder.

require "runtime_analysis/failsafe"

module RuntimeAnalysis
  module Trace
    class Recorder
      module SafeSteps
        FRAMES = Failsafe.frames
        FAILED = Failsafe.failed

        # rubocop:disable Metrics/MethodLength -- hot path: split, it is a frame and a call more for every recorded call
        def before(id, receiver, args, kwargs, depth)
          state = floor = nil
          token = Failsafe.masked do
            floor = Failsafe.rescued { (state = State.current).depth }
            settled(state, floor, begun(id, receiver, args, kwargs, depth)) if state
          end
          entered = true
          token
        ensure
          put_back(state, floor) unless entered
        end
        # rubocop:enable Metrics/MethodLength

        def finish(token, error, result)
          safely { |state| finished(state, token, error, result) }
        end

        def outcome(token, error, result)
          Failsafe.attempt { complete(token, error, result) }
        end

        def exit_tree
          safely { |state| leave(state) }
        end

        private

        def begun(id, receiver, args, kwargs, depth)
          head = Failsafe.rescued { capture_head(id, receiver) }
          return head unless head.instance_of?(Array)

          caller_locations(depth + FRAMES + 2, 1) in [site]
          Failsafe.rescued { emit_tail(head, receiver, args, kwargs, site) }
        end

        def settled(state, floor, answer)
          FAILED.equal?(answer) ? put_back(state, floor) : answer
        end

        def finished(state, token, error, result)
          complete(token, error, result)
        ensure
          leave(state, error)
        end

        def safely(&)
          Failsafe.guard { leaving(State.current, &) }
        end

        def leaving(state)
          floor = state.depth.pred.clamp(0..)
          yield state
        ensure
          settle(state, floor)
        end

        def put_back(state, floor)
          Failsafe.guard { settle(state, floor) }
          nil
        end

        def settle(state, floor)
          (state.depth - floor).times { leave(state) }
        ensure
          (state.depth - floor).times { state.leave }
        end
      end
    end
  end
end
