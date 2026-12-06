# frozen_string_literal: true

require_relative "index"
require_relative "receiver"
require_relative "writers"

module RuntimeAnalysis
  module Trace
    class NilOrigin
      class Stored
        def self.alive(id) = Row.alive(id)

        def initialize(index)
          @index = index
        end

        def cause(owner, attr)
          klass = owner.klass || sole_model_with(attr)
          facts = @index.model(klass) or return nil
          Attribute.new(@index, klass, facts, attr, Row.find(owner.id)).told
        end

        private

        def sole_model_with(attr)
          found = @index.models_with(attr)
          found.first if found.size == 1
        end

        module Row
          module_function

          def find(id)
            object = alive(id)
            object if object.respond_to?(:read_attribute_before_type_cast)
          end

          def alive(id)
            ObjectSpace._id2ref(id) if id
          rescue RangeError, NoMethodError
            nil
          end

          def set?(row, name)
            !row.read_attribute_before_type_cast(name).nil?
          end

          def facts(row, added_at)
            created, updated = %w[created_at updated_at].map { |name| row.read_attribute(name) }
            return [] unless created && updated

            [("created_before_column_added" if before?(created, added_at)), since(created, updated)].compact
          end

          def since(created, updated)
            created == updated ? "never_updated" : "updated_after_created"
          end

          def before?(created, added_at)
            stamp = added_at.to_s
            stamp.size == 14 && created.utc.strftime("%Y%m%d%H%M%S") < stamp
          end
        end

        class Attribute
          def initialize(index, klass, facts, attr, row)
            @index = index
            @klass = klass
            @facts = facts
            @attr = attr
            @row = row
          end

          def told
            return unsaved if @row.respond_to?(:new_record?) && @row.new_record?

            assoc = @index.association(@klass, @attr)
            assoc ? linked(assoc) : value
          end

          private

          def table = @facts.fetch("table")

          def unsaved
            { kind: "never_assigned",
              because: "this #{@klass} was built in this request and is not saved, and was given no #{@attr}" }
          end

          def linked(assoc)
            association(assoc) unless assoc.fetch("kind") == "has_many"
          end

          def association(assoc)
            return other_side(assoc) unless assoc.fetch("kind") == "belongs_to"
            return unread(assoc.fetch("key")) unless @row

            key = assoc.fetch("key")
            Row.set?(@row, key) ? gone(key, assoc.fetch("model")) : null(key)
          end

          def other_side(assoc)
            { kind: "nothing_matched", because: "no row of #{assoc.fetch("model")} belongs to this #{@klass}" }
          end

          def gone(key, model)
            { kind: "nothing_matched", because: "#{table}.#{key} is set and no row of #{model} has that id" }
          end

          def unread(key)
            return unless nullable(key)

            { because: "#{table}.#{key} could not be read: it is NULL, or set with no such row",
              writers: writers(key, []) }
          end

          def value
            return null(@attr) unless @facts["enums"].to_a.include?(@attr)
            return unless @row

            Row.set?(@row, @attr) ? unnamed : null(@attr)
          end

          def unnamed
            { kind: "nothing_matched", because: "#{table}.#{@attr} holds a value the enum does not name" }
          end

          def nullable(column)
            facts = @facts.fetch("columns")[column]
            facts if facts && facts["null"]
          end

          def null(column)
            facts = nullable(column) or return nil
            stored(column, facts, @row ? Row.facts(@row, facts["added_at"]) : [])
          end

          def stored(column, facts, row)
            { kind: "stored_null", because: "#{table}.#{column} #{read}", schema: schema(facts),
              row: (row unless row.empty?), audit: @facts["audit"], writers: writers(column, row) }
          end

          def read
            return "is NULL in this #{@klass}" if @row

            "read nil on this #{@klass}; no row was read, so it is NULL if the record was saved"
          end

          def writers(column, row) = Writers.new(@index.writers(@klass, column), row).told

          def schema(facts)
            { nullable: true, default: facts["default"] == true, added_by: facts["added_by"]&.transform_keys(&:to_sym),
              backfilled: facts["backfilled"] }.compact
          end
        end
      end
    end
  end
end
