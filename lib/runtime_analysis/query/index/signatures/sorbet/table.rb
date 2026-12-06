# frozen_string_literal: true

# no-unit-test: asserted through ../sorbet_spec.rb, which reads the classes a file declares.

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Sorbet
          class Table
            attr_reader :classes

            def initialize
              @classes = {}
            end

            def entry(klass)
              @classes[klass || "Object"] ||= {}
            end

            def returns(klass, name, overload, class_method)
              part(klass, class_method ? "class_methods" : "methods")[name] = [overload] if overload
            end

            def takes(klass, name, parameters, class_method)
              part(klass, class_method ? "class_params" : "params")[name] = parameters if parameters
            end

            def mixed(klass, part, names)
              entry(klass)[part] = (names + entry(klass).fetch(part, [])).uniq
            end

            private

            def part(klass, name)
              entry(klass)[name] ||= {}
            end
          end
        end
      end
    end
  end
end
