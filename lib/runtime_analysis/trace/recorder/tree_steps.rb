# frozen_string_literal: true

# no-unit-test: asserted through recorder_spec.rb, which records calls through the recorder.

module RuntimeAnalysis
  module Trace
    class Recorder
      module TreeSteps
        NOT_RETURNED = Object.new.freeze

        private

        def leave(state, error = nil)
          state.leave
          @hold.tree_ended(state, error) if @hold && state.idle?
        end

        def enter(state, id, receiver, entry)
          entered = state.enter(FrameKey.of(id, receiver, entry), gem: gem?(entry))
          @hold&.tree_began(state) if entered.fetch(1) == 1
          entered
        end

        def traced(token)
          # rubocop:disable Style/SpecialGlobalVars -- host program: $ERROR_INFO needs English, which is not loaded into it
          handled = $!
          # rubocop:enable Style/SpecialGlobalVars
          result = NOT_RETURNED
          result = yield
        ensure
          closed(token, Unwinding.since(handled), result)
        end

        def closed(token, error, result)
          safely do |state|
            error || !NOT_RETURNED.equal?(result) ? finished(state, token, error, result) : leave(state)
          end
        end
      end
    end
  end
end
