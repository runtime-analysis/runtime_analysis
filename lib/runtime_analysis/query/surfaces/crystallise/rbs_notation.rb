# frozen_string_literal: true

require_relative "notation"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        module RbsNotation
          extend Notation

          HOLDERS = { "Array" => 1, "Hash" => 2, "Set" => 1, "Range" => 1 }.freeze

          class << self
            def untyped = "untyped"

            private

            def only_nil = "nil"

            def union(present)
              present.join(" | ")
            end

            def optional(present)
              present.size > 1 ? "(#{union(present)})?" : "#{present.first}?"
            end

            def one(name, *held)
              return a_class(itself_of(held)) if name == "Class"

              takes = HOLDERS[name]
              takes ? holding(name, held, takes) : name
            end

            def a_class(itself)
              itself ? "singleton(#{itself})" : "Class"
            end
          end
        end
      end
    end
  end
end
