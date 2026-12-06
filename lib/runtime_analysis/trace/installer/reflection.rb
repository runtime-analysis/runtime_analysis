# frozen_string_literal: true

# no-unit-test: asserted through trace_spec.rb, which reflects on wrapped methods while recording.

require "runtime_analysis/native"

module RuntimeAnalysis
  module Trace
    class Installer
      module Reflection
        SOURCE_LOCATION = ::UnboundMethod.instance_method(:source_location)
        INSTANCE_METHOD = ::Module.instance_method(:instance_method)

        module Lookup
          def instance_method(name) = Reflection.beneath(super)
          def public_instance_method(name) = Reflection.beneath(super)
        end

        Native.wrapper.lookups_on(Lookup) if Native.loaded?

        module SingletonLookup
          def define_singleton_method(name, *body)
            super(name, *Trace.unwrapped(body))
          end
        end

        def arity = Reflection.answer(self, :arity) { super }
        def parameters = Reflection.answer(self, :parameters) { super }
        def source_location = Reflection.answer(self, :source_location) { super }

        def self.source_location(method) = SOURCE_LOCATION.bind_call(method)
        def self.raw_instance_method(mod, name) = INSTANCE_METHOD.bind_call(mod, name)

        def self.beneath(method) = Trace.wrapped_original(method) || method

        def self.answer(method, reader)
          original = Trace.wrapped_original(method)
          original ? original.public_send(reader) : yield
        end

        def self.install
          Method.prepend(self)
          UnboundMethod.prepend(self)
          Module.prepend(Lookup)
          Object.prepend(SingletonLookup)
        end
      end
    end
  end
end
