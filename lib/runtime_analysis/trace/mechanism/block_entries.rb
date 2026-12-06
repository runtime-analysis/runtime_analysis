# frozen_string_literal: true

# no-unit-test: asserted through trace_spec.rb, pure_wrapper_spec.rb and the wrapper specs, which
# record calls through these.

module RuntimeAnalysis
  module Trace
    module Mechanism
      module BlockEntries
        def record(id, receiver, args, kwargs, &)
          return yield unless enabled?

          @recorder.record(id, receiver, args, kwargs, &)
        end

        def record_spread(id, receiver, *args, **kwargs, &)
          return yield unless enabled?

          @recorder.record(id, receiver, args, kwargs, &)
        end

        def call_displaced(displaced, receiver, *args, **kwargs, &block)
          id, beneath = displaced
          record(id, receiver, args, kwargs) { beneath.bind_call(receiver, *args, **kwargs, &block) }
        end
      end
    end
  end
end
