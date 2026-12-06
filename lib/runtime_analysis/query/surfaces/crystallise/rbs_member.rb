# frozen_string_literal: true

require_relative "rbs_notation"
require_relative "lexical"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        class RbsMember
          FORMS = { required: "%<type>s %<name>s", post: "%<type>s %<name>s", optional: "?%<type>s %<name>s",
                    rest: "*%<type>s %<name>s", keyword: "%<name>s: %<type>s",
                    optional_keyword: "?%<name>s: %<type>s", keyrest: "**%<type>s %<name>s" }.freeze
          BLOCK = " ?{ (*untyped) -> untyped }"

          def initialize(observed, lexical)
            @observed = observed
            @method = observed.method
            @lexical = lexical
          end

          def to_s
            "#{"private " if @method.visibility == :private}def #{"self." if @method.class_method}#{@method.name}: " \
              "(#{parameters.join(", ")})#{BLOCK if block?} -> #{result}"
          end

          private

          def parameters
            @observed.parameters.reject { |each| each.kind == :block }.map do |each|
              format(FORMS.fetch(each.kind), type: written(each.type), name: each.name).rstrip
            end
          end

          def block?
            @observed.yields? || @observed.parameters.any? { |each| each.kind == :block }
          end

          def result
            @observed.initializer? ? "void" : written(@observed.result)
          end

          def written(type)
            RbsNotation.of(@lexical.type(type))
          end
        end
      end
    end
  end
end
