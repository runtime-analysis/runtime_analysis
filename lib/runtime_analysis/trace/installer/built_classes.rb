# frozen_string_literal: true

# no-unit-test: asserted through class_builders_spec.rb, which records the readers of built classes.

module RuntimeAnalysis
  module Trace
    class Installer
      module BuiltClasses
        def on_built(klass, names, site)
          return unless for_the_app?(klass, site)

          ask_host([]) { fields_of(klass, names) }.each { |name| adopt(klass, name, site) }
        end

        private

        def for_the_app?(klass, site)
          # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
          Module === klass && @inclusion.include?(site.path) && keyable?(klass)
          # rubocop:enable Style/CaseEquality
        end

        def adopt(klass, name, site)
          sites[[klass, name]] = [site.path, site.lineno]
          on_defined(klass, name, class_method: false)
        end

        def fields_of(klass, names)
          readers = names.grep(Symbol) + names.grep(String).map(&:to_sym)
          readers.flat_map { |name| [name, :"#{name}="] }.select { |name| klass.method_defined?(name) }
        end

        def location_of(target, name, method)
          sites[[target, name]] || method&.source_location
        end

        def sites
          @sites ||= {}
        end
      end
    end
  end
end
