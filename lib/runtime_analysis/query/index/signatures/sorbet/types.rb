# frozen_string_literal: true

# no-unit-test: asserted through ../sorbet_spec.rb, which reads each kind of Sorbet type as a class name.

require "runtime_analysis/ruby_parsing"
require "runtime_analysis/query/nodes"
require "runtime_analysis/query/index/signatures/written"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Sorbet
          class Types
            HOLDERS = { "T::Array" => "Array", "T::Hash" => "Hash", "T::Set" => "Set", "T::Range" => "Range",
                        "T::Enumerable" => "Enumerable", "T::Enumerator" => "Enumerator" }.freeze
            NAMED = { "T::Boolean" => "bool", "T::Class" => "Class" }.freeze
            LITERALS = RubyParsing.by_kind(array_node: ["Array"], hash_node: ["Hash"])
            WRAPPERS = { nilable: :nilable, class_of: :a_class }.freeze
            FIXED = { self_type: ["self"], attached_class: ["self"], proc: ["Proc"] }.freeze

            def initialize(nesting)
              @nesting = nesting
            end

            def read(node)
              return constant(node) if RubyParsing.constant?(node)

              RubyParsing.call?(node) ? call(node) : LITERALS[RubyParsing.kind(node)]
            end

            def constant(node)
              name = name_of(node)
              name && [NAMED[name.delete_prefix("::")] || Written.within(name, @nesting)]
            end

            private

            def name_of(node)
              RubyParsing.full_name(node)
            end

            def call(node)
              return on_t(node) if t?(node.receiver)
              return holder(node) if node.name == :[]

              ["Proc"] if a_proc?(node)
            end

            def t?(node)
              RubyParsing.constant?(node) && node.name == :T
            end

            def on_t(node)
              return union(arguments(node)) if node.name == :any

              reader = WRAPPERS[node.name]
              reader ? __send__(reader, arguments(node).first) : FIXED[node.name]
            end

            def arguments(node)
              Array(node.arguments&.arguments)
            end

            def a_class(argument)
              itself = read(argument)
              [itself ? ["Class", itself] : "Class"]
            end

            def nilable(argument)
              read(argument)&.+(["nil"])
            end

            def union(arguments)
              types = arguments.map { |argument| read(argument) }
              types.flatten(1).uniq unless types.any?(&:nil?)
            end

            def holder(node)
              held = HOLDERS[name_of(node.receiver).to_s.delete_prefix("::")]
              return constant(node.receiver) unless held

              [[held, *arguments(node).map { |argument| read(argument) }]]
            end

            def a_proc?(node)
              return node.name == :proc if t?(node.receiver)

              RubyParsing.call?(node.receiver) && a_proc?(node.receiver)
            end
          end
        end
      end
    end
  end
end
