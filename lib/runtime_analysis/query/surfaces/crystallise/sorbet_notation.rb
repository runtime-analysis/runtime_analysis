# frozen_string_literal: true

# no-unit-test: asserted through notation_spec.rb, which writes each type both ways.

require_relative "notation"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        module SorbetNotation
          extend Notation

          HOLDERS = { "Array" => ["T::Array", 1], "Hash" => ["T::Hash", 2], "Set" => ["T::Set", 1],
                      "Range" => ["T::Range", 1] }.freeze

          class << self
            def untyped = "T.untyped"

            private

            def only_nil = "NilClass"

            def union(present)
              present.size > 1 ? "T.any(#{present.join(", ")})" : present.first
            end

            def optional(present)
              "T.nilable(#{union(present)})"
            end

            def a_class(itself)
              itself ? "T.class_of(#{itself})" : "T::Class[T.anything]"
            end

            def one(name, *held)
              return "T::Boolean" if name == "bool"
              return a_class(itself_of(held)) if name == "Class"

              holder, takes = HOLDERS[name]
              holder ? holding(holder, held, takes) : name
            end
          end
        end
      end
    end
  end
end
