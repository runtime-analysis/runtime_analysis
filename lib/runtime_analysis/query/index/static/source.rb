# frozen_string_literal: true

# no-unit-test: asserted through ../../index_spec.rb, and through crystallise_spec.rb, which writes each sig
# above the method it finds here.

require "runtime_analysis/ruby_parsing"
require "runtime_analysis/query/index/signatures"
require_relative "code_visitor"

module RuntimeAnalysis
  module Query
    module Index
      class Static
        class Source
          class Definitions < RubyParsing.visitor
            attr_reader :by_line, :signed

            def initialize
              super()
              @by_line = {}
              @signed = []
            end

            def visit_statements_node(node)
              node.body.each_cons(2) { |above, below| @signed << below.start_line if sig?(above) }
              super
            end

            def sig?(node)
              RubyParsing.call?(node) && Signatures.sig?(node)
            end

            def visit_def_node(node)
              @by_line[node.start_line] = node
              super
            end
          end

          def initialize(text)
            @tree = RubyParsing.tree_of(text)
          end

          def methods
            @methods ||= visit(CodeVisitor.new(nil)).methods
          end

          def definition(method)
            definitions.by_line[method.line]
          end

          def signed?(definition)
            definitions.signed.include?(definition.start_line)
          end

          def visit(visitor)
            @tree.accept(visitor)
            visitor
          end

          private

          def definitions
            @definitions ||= visit(Definitions.new)
          end
        end
      end
    end
  end
end
