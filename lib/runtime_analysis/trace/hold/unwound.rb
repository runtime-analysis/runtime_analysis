# frozen_string_literal: true

# no-unit-test: asserted through trace/hold_spec.rb, which keeps objects in a request and asks for them.

module RuntimeAnalysis
  module Trace
    class Hold
      class Unwound
        NEAREST_THE_RAISE = 32
        CAUSE = ::Exception.instance_method(:cause)

        attr_reader :objects

        def add(object, error)
          @objects = [] unless raised_because_of_the_last?(error)
          @error = error
          @objects << object unless @objects.size == NEAREST_THE_RAISE || @objects.last.equal?(object)
        end

        private

        def raised_because_of_the_last?(error)
          return false unless error

          error.equal?(@error) || raised_because_of_the_last?(CAUSE.bind_call(error))
        end
      end
    end
  end
end
