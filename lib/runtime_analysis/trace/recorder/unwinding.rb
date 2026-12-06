# frozen_string_literal: true

# no-unit-test: asserted through exception_untouched_spec.rb, trace_spec.rb and hold_spec.rb, which
# raise and throw through recorded calls.

module RuntimeAnalysis
  module Trace
    class Recorder
      module Unwinding
        SAME = ::BasicObject.instance_method(:equal?)

        module_function

        def since(handled)
          # rubocop:disable Style/SpecialGlobalVars -- host program: $ERROR_INFO needs English, which is not loaded into it
          error = $!
          # rubocop:enable Style/SpecialGlobalVars
          error unless SAME.bind_call(error, handled)
        end
      end
    end
  end
end
