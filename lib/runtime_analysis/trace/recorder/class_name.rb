# frozen_string_literal: true

module RuntimeAnalysis
  module Trace
    class Recorder
      module ClassName
        KLASS = ::Kernel.instance_method(:class)
        OBJECT_ID = ::Kernel.instance_method(:object_id)
        NAME = ::Module.instance_method(:name)
        ANCESTORS = ::Module.instance_method(:ancestors)
        NO_ID_KEPT = 0
        OWN = "RuntimeAnalysis::"

        module_function

        def of(receiver)
          klass = class_of(receiver)
          NAME.bind_call(klass) || anonymous(klass)
        end

        def of_value(value)
          # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
          Module === value ? "#<Class:#{of(value)}>" : of(value)
          # rubocop:enable Style/CaseEquality
        end

        def id_of(object)
          return NO_ID_KEPT if id_made_from_value?(object)

          OBJECT_ID.bind_call(object)
        end

        def id_made_from_value?(object)
          # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
          Integer === object || Float === object || Symbol === object
          # rubocop:enable Style/CaseEquality
        end

        def class_of(receiver)
          # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
          Module === receiver ? receiver : KLASS.bind_call(receiver)
          # rubocop:enable Style/CaseEquality
        end

        def anonymous(klass)
          names = superclasses_first(klass).filter_map { |mod| NAME.bind_call(mod) }
          "#{names.find { |name| !name.start_with?(OWN) }}(anonymous)"
        end

        def superclasses_first(klass)
          # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
          added_below_object(klass).partition { |mod| Class === mod }.flatten
          # rubocop:enable Style/CaseEquality
        end

        def added_below_object(klass)
          below_object = ANCESTORS.bind_call(klass).take_while { |mod| !Object.equal?(mod) }
          below_object.reject { |mod| BasicObject.equal?(mod) }
        end
      end
    end
  end
end
