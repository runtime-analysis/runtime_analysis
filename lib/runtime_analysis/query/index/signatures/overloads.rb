# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Overloads
          FIRST_ARGUMENT_CLASS = 3

          module_function

          def chosen(overloads, arguments: nil, first: nil, block: false)
            fitting = fitting(overloads, arguments, block)
            exact = first ? fitting.select { |overload| overload.fetch(FIRST_ARGUMENT_CLASS) == first } : []
            (exact.empty? ? fitting : exact).flat_map(&:last).uniq
          end

          def fitting(overloads, arguments, block)
            fitting = overloads.select { |overload| fits?(overload, arguments, block) }
            fitting.empty? ? overloads : fitting
          end

          def fits?((takes_block, fewest, most, _first, _returns), arguments, block)
            return false unless (takes_block == 1) == block

            arguments.nil? || (arguments >= fewest && (most == -1 || arguments <= most))
          end
        end
      end
    end
  end
end
