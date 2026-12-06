# frozen_string_literal: true

# no-unit-test: asserted through trace/nil_origin_spec.rb, which names inherited methods and templates.

module RuntimeAnalysis
  module Trace
    class NilOrigin
      module Named
        TEMPLATES = %w[.erb .haml .slim .builder .jbuilder .rabl].freeze

        module_function

        def identity(frame, root)
          file = frame.fetch(2)
          TEMPLATES.include?(File.extname(file)) ? file.delete_prefix("#{root}/") : called(frame)
        end

        def called((klass, name, _file, _line, class_method))
          const = NilOrigin.constant(klass)
          class_method ? of_class(const, name, klass) : "#{instance_owner(const, name, klass)}##{name}"
        end

        def instance_owner(const, name, klass)
          const.instance_method(name).owner.name || klass
        rescue NameError
          klass
        end

        def of_class(const, name, klass)
          definer = class_definer(const, name)
          return "#{Recorder.class_names.of(definer.attached_object)}.#{name}" if definer&.singleton_class?

          owner = definer&.name
          owner ? "#{owner}##{name}" : "#{klass}.#{name}"
        end

        def class_definer(const, name)
          above = const ? const.singleton_class.ancestors : []
          above.find { |mod| !Trace.wraps?(mod) && defines?(mod, name) }
        end

        def defines?(mod, name)
          mod.method_defined?(name, false) || mod.private_method_defined?(name, false)
        end
      end
    end
  end
end
