# frozen_string_literal: true

# no-unit-test: asserted through ../sorbet_spec.rb, which reads each parameter a sig types.

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Sorbet
          class Signed
            def initialize(definition, sig, types)
              @name = definition.name.to_s
              @list = definition.parameters
              @sig = sig
              @types = types
            end

            def into(table, klass, class_method)
              table.returns(klass, @name, overload, class_method)
              table.takes(klass, @name, parameters, class_method)
            end

            private

            def overload
              returns = @types.read(@sig.result)
              returns && [0, fewest, most, first, returns]
            end

            def parameters
              taken = { "positional" => positional, "keywords" => keywords }
              taken unless positional.none? && keywords.empty?
            end

            def positional
              [*list(:requireds), *list(:optionals)].map { |each| type_of(each) }
            end

            def keywords
              list(:keywords).to_h { |each| [each.name.to_s, type_of(each)] }.compact
            end

            def list(kind)
              @list ? @list.public_send(kind) : []
            end

            def type_of(parameter)
              written = @sig.parameters[parameter.name] if parameter.respond_to?(:name)
              @types.read(written)
            end

            def fewest
              list(:requireds).size + list(:posts).size
            end

            def most
              @list&.rest ? -1 : fewest + list(:optionals).size
            end

            def first
              type = type_of(list(:requireds).first)
              type.first if type&.size == 1 && type.first.instance_of?(String)
            end
          end
        end
      end
    end
  end
end
