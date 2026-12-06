# frozen_string_literal: true

# no-unit-test: asserted through trace_spec.rb, whose examples alias wrapped methods, to themselves among others.

module RuntimeAnalysis
  module Trace
    class Installer
      module AliasRepair
        private

        def restore_displaced(target, name)
          source = displaced_original(target, name)
          redefine(target, name, source, visibility_of(target, name)) if source
        end

        def displaced_original(target, name)
          own = own_entry(target, name)
          holder = wrapper_holder(own, target)
          @originals.fetch([holder, own.original_name]) if holder
        rescue NameError
          nil
        end

        def own_entry(target, name)
          method = raw_method(target, name)
          own = @wrapper.own?(method.owner) ? method.super_method : method
          own unless @wrapper.own?(own.owner)
        end

        def wrapper_holder(own, target)
          return target if alias_of_wrapper?(own, target)

          attached = attached_module(target)
          attached if attached && function_copy?(own, attached)
        end

        def alias_of_wrapper?(own, target)
          wrapper = raw_method(target, own.original_name)
          @wrapper.own?(wrapper.owner) && own.inspect.include?(wrapper.owner.inspect)
        end

        def function_copy?(own, attached)
          wrapper = raw_method(attached, own.original_name)
          @wrapper.own?(wrapper.owner) && body_location(own) == body_location(wrapper)
        end

        def body_location(method)
          Reflection.source_location(method)
        end

        def attached_module(target)
          target.attached_object if target.singleton_class?
        end

        def redefine(target, name, source, visibility)
          target.define_method(name, source)
          target.__send__(visibility, name)
        end

        def visibility_of(target, name)
          return :private if target.private_method_defined?(name)

          target.protected_method_defined?(name) ? :protected : :public
        end
      end
    end
  end
end
