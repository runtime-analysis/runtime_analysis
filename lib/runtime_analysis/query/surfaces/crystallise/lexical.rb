# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        class Lexical
          def initialize(nesting, known)
            @nesting = nesting
            @known = known
          end

          def name(full)
            short = shortest(full)
            hidden?(short, full) ? "::#{full}" : short
          end

          def type(type)
            type&.map { |each| each.instance_of?(Array) ? holding(*each) : name(each) }
          end

          private

          def holding(holder, *held)
            [name(holder), *held.map { |each| type(each) }]
          end

          def shortest(full)
            around = @nesting.map { |each| "#{each}::" }.select { |prefix| full.start_with?(prefix) }
            full.delete_prefix(around.max_by(&:size).to_s)
          end

          def hidden?(short, full)
            first = short.split("::").first
            @nesting.any? do |each|
              found = "#{each}::#{first}"
              @known.include?(found) && !full.start_with?(found)
            end
          end
        end
      end
    end
  end
end
