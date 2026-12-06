# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        module Notation
          def of(type)
            return untyped if type.nil? || type.empty?

            written((type - ["nil"]).map { |each| one(*each) }, type.include?("nil"))
          end

          private

          def written(present, maybe_nil)
            return only_nil if present.empty?

            maybe_nil ? optional(present) : union(present)
          end

          def itself_of(held)
            held.first.first if held.first&.size == 1 && held.first.first.instance_of?(String)
          end

          def holding(name, held, takes)
            "#{name}[#{Array.new(takes) { |index| of(held.at(index)) }.join(", ")}]"
          end
        end
      end
    end
  end
end
