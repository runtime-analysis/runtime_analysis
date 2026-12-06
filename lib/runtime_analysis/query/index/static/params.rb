# frozen_string_literal: true

# no-unit-test: asserted through ../static_spec.rb, whose #methods examples read each kind of parameter.

require "runtime_analysis/ruby_parsing"

module RuntimeAnalysis
  module Query
    module Index
      class Static
        module Params
          module_function

          def list(parameters)
            [*required(parameters), *optional(parameters), *rest(parameters), *keywords(parameters),
             *keyword_rest(parameters), *block(parameters)]
          end

          def required(parameters)
            parameters.requireds.map { |param| [param.respond_to?(:name) ? param.name : :destructured, :req] }
          end

          def optional(parameters)
            parameters.optionals.map { |param| [param.name, :opt] }
          end

          def rest(parameters)
            named(parameters.rest, :rest)
          end

          def keywords(parameters)
            parameters.keywords.map do |param|
              [param.name, RubyParsing.kind(param) == :required_keyword_parameter_node ? :keyreq : :key]
            end
          end

          def keyword_rest(parameters)
            named(parameters.keyword_rest, :keyrest)
          end

          def block(parameters)
            named(parameters.block, :block)
          end

          def named(node, kind)
            [[node.name, kind]] if node.respond_to?(:name) && node.name
          end
        end
      end
    end
  end
end
