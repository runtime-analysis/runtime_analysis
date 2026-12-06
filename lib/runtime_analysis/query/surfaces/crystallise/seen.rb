# frozen_string_literal: true

require "runtime_analysis/query/surfaces/class_value"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        module Seen
          NAMED = /\A[A-Z]\w*(::[A-Z]\w*)*\z/
          DOUBLE = /\ARSpec::Mocks::/
          WRITTEN = { "TrueClass" => "bool", "FalseClass" => "bool", "NilClass" => "nil" }.freeze
          PRIVATE_IN_RAILS = { /::ActiveRecord_Relation\z/ => "ActiveRecord::Relation",
                               /::ActiveRecord_AssociationRelation\z/ => "ActiveRecord::AssociationRelation",
                               /::ActiveRecord_Associations_CollectionProxy\z/ =>
                                 "ActiveRecord::Associations::CollectionProxy" }.freeze
          HELD = { "Array" => %i[elements], "Hash" => %i[keys elements] }.freeze

          module_function

          def enforced = Enforced

          def type(shape, enforced: false)
            real = real_classes(shape, enforced)
            ordered(real).map { |name| holding(name, shape, enforced) } if nameable?(real)
          end

          def real_classes(shape, enforced)
            seen = shape ? shape.classes : {}
            real = seen.reject { |name, _| DOUBLE.match?(name) }
            return real unless enforced

            real.size < seen.size ? {} : nameable_at_runtime(real)
          end

          def nameable_at_runtime(classes)
            pooled(classes) { |name| PRIVATE_IN_RAILS.find { |pattern, _| pattern.match?(name) }&.last || name }
          end

          def nameable?(classes)
            !classes.empty? && classes.keys.all? { |name| NAMED.match?(ClassValue.of(name) || name) }
          end

          def ordered(classes)
            names = counted(classes).sort_by { |name, count| [-count, name] }.map(&:first)
            (names - ["nil"]) + (names & ["nil"])
          end

          def counted(classes)
            pooled(classes) { |name| WRITTEN.fetch(name, name) }
          end

          def pooled(classes)
            classes.group_by { |name, _| yield name }.transform_values { |seen| seen.sum(&:last) }
          end

          def holding(name, shape, enforced)
            itself = ClassValue.of(name)
            return ["Class", [itself]] if itself

            held = HELD.fetch(name, []).map { |part| type(shape[part], enforced: enforced) }
            held.any? ? [name, *held] : name
          end

          module Enforced
            def self.type(shape)
              Seen.type(shape, enforced: true)
            end
          end
        end
      end
    end
  end
end
