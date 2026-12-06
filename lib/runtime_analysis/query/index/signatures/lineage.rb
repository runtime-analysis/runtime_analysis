# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        class Lineage
          ROOTS = %w[Object Kernel BasicObject].freeze

          def initialize(classes)
            @classes = classes
            @of = {}
          end

          def of(klass)
            @of[klass] ||= (walk(klass, []) + ROOTS).uniq
          end

          def of_class(klass)
            superclasses(klass).flat_map do |owner|
              [[owner, "class_methods"], *extended(owner).map { |mod| [mod, "methods"] }]
            end
          end

          def of_parameters(klass, class_method)
            return of(klass).map { |owner| [owner, "params"] } unless class_method

            superclasses(klass).map { |owner| [owner, "class_params"] }
          end

          def superclasses(klass, below = [])
            return below if klass.nil? || below.include?(klass)

            superclasses(@classes.dig(klass, "superclass"), [*below, klass])
          end

          private

          def extended(owner)
            Array(@classes.dig(owner, "extends")).flat_map { |mod| of(mod) - ROOTS }
          end

          def walk(klass, seen)
            parents(klass).reduce(seen + [klass]) do |found, parent|
              found.include?(parent) ? found : walk(parent, found)
            end
          end

          def parents(klass)
            entry = @classes[klass] || {}
            [*entry["ancestors"], *entry["superclass"]]
          end
        end
      end
    end
  end
end
