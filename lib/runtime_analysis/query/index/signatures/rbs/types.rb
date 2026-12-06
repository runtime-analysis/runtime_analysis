# frozen_string_literal: true

# no-unit-test: asserted through ../rbs_spec.rb, which reads each kind of RBS type as a class name.

require_relative "library"
require "runtime_analysis/query/index/signatures/written"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Rbs
          class Types
            FIXED = { self: ["self"], instance: ["self"], bool: ["bool"], nil: ["nil"], tuple: ["Array"],
                      record: ["Hash"], proc: ["Proc"] }.freeze
            BUILT = { class_instance: :instance, optional: :optional, union: :union, literal: :literal,
                      type_alias: :aliased, class_singleton: :singleton }.freeze
            LITERALS = { TrueClass => "bool", FalseClass => "bool", Symbol => "Symbol", Integer => "Integer",
                         String => "String" }.freeze
            DEEPEST_ALIAS = 4

            def self.plain(type_name)
              type_name.to_s.delete_prefix("::")
            end

            def initialize(env, nesting = nil)
              @env = env
              @nesting = nesting
            end

            def named(type_name)
              Written.within(type_name.to_s, @nesting)
            end

            def of(type, depth = 0)
              kind = Library.kind(type)
              FIXED.fetch(kind) { built(kind, type, depth) }
            end

            private

            def built(kind, type, depth)
              reader = BUILT[kind]
              __send__(reader, type, depth) if reader
            end

            def instance(type, depth)
              name = named(type.name)
              held = type.args.map { |each| of(each, depth) }
              [held.any? ? [name, *held] : name]
            end

            def singleton(type, _depth)
              [["Class", [named(type.name)]]]
            end

            def optional(type, depth)
              of(type.type, depth)&.+(["nil"])
            end

            def union(type, depth)
              names = type.types.map { |each| of(each, depth) }
              names.flatten(1).uniq unless names.any?(&:nil?)
            end

            def literal(type, _depth)
              [LITERALS.fetch(type.literal.class)]
            end

            def aliased(type, depth)
              declared = @env.type_alias_decls[type.name] if depth < DEEPEST_ALIAS
              of(declared.decl.type, depth + 1) if declared
            end
          end
        end
      end
    end
  end
end
