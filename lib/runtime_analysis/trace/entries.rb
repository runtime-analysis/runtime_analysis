# frozen_string_literal: true

# no-unit-test: asserted through runtime_analysis_spec.rb and trace_spec.rb, which name trees through
# these, and failsafe_recording_spec.rb, which makes each step of naming a request fail.

module RuntimeAnalysis
  module Trace
    module Entries
      def entry_point
        State.current.entry_point
      end

      def entry_point=(identity)
        State.current.entry_point = identity
      end

      def with_entry_point(identity)
        previous = entry_point
        self.entry_point = identity
        yield
      ensure
        self.entry_point = previous
      end

      def inner_entry
        State.current.inner_entry
      end

      def with_inner_entry(identity)
        replaced = Failsafe.attempt { replace_inner_entry(identity) }
        Failsafe.attempt { @recorder.stamp_inner_entry } if enabled?
        yield
      ensure
        Failsafe.attempt { replaced.first.inner_entry = replaced.last } if replaced
      end

      private

      def replace_inner_entry(identity)
        previous = inner_entry
        state = State.current
        state.inner_entry = identity
        [state, previous]
      end
    end
  end
end
