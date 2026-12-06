# frozen_string_literal: true

# no-unit-test: asserted through ../rbs_spec.rb, whose overloaded methods it reads.

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Rbs
          class Overload
            def initialize(method_type, types)
              @function = method_type.type
              @block = method_type.block
              @types = types
            end

            def to_a
              returns = positional? && @types.of(@function.return_type)
              returns && [takes_block, fewest, most, first, returns.sort_by(&:to_s)]
            end

            def parameters
              return nil unless positional?

              taken = { "positional" => positional, "keywords" => keywords }
              taken unless positional.none? && keywords.empty?
            end

            private

            def positional?
              @function.respond_to?(:required_positionals)
            end

            def takes_block
              @block&.required ? 1 : 0
            end

            def positional
              [*@function.required_positionals, *@function.optional_positionals].map { |each| @types.of(each.type) }
            end

            def keywords
              named = @function.required_keywords.merge(@function.optional_keywords)
              named.to_h { |name, each| [name.to_s, @types.of(each.type)] }.compact
            end

            def fewest
              @function.required_positionals.size + @function.trailing_positionals.size
            end

            def most
              @function.rest_positionals ? -1 : fewest + @function.optional_positionals.size
            end

            def first
              parameter = @function.required_positionals.first
              names = parameter && @types.of(parameter.type)
              [*names.first].first if names&.size == 1
            end
          end
        end
      end
    end
  end
end
