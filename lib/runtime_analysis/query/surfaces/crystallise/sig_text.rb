# frozen_string_literal: true

# no-unit-test: asserted through observed_spec.rb, which reads the sig written for each method.

require_relative "sorbet_notation"
require_relative "lexical"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        class SigText
          ROOM = 100

          def initialize(observed, lexical)
            @observed = observed
            @lexical = lexical
          end

          def lines(room = ROOM)
            one = "sig { #{[("params(#{typed.join(", ")})" unless typed.empty?), tail].compact.join(".")} }"
            one.size <= room ? [one] : spread
          end

          private

          def typed
            @observed.parameters.map { |each| "#{each.name}: #{written(each.type)}" }
          end

          def tail
            @observed.initializer? ? "void" : "returns(#{written(@observed.result)})"
          end

          def written(type)
            SorbetNotation.of(@lexical.type(type))
          end

          def spread
            return ["sig do", "  #{tail}", "end"] if typed.empty?

            ["sig do", "  params(", *typed.map { |each| "    #{each}," }.tap { |all| all.last.chomp!(",") },
             "  ).#{tail}", "end"]
          end
        end
      end
    end
  end
end
