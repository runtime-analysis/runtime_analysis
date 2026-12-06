# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Layers
          LISTS = %w[ancestors extends].freeze

          module_function

          def merged(beneath, over)
            beneath.merge(over) { |_klass, below, above| entry(below, above) }
          end

          def entry(below, above)
            (below.keys | above.keys).to_h { |part| [part, part(part, below[part], above[part])] }
          end

          def part(name, below, above)
            return (Array(above) + Array(below)).uniq if LISTS.include?(name)

            name == "superclass" ? above || below : below.to_h.merge(above.to_h)
          end
        end
      end
    end
  end
end
