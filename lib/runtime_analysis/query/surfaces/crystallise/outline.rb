# frozen_string_literal: true

# no-unit-test: asserted through ../crystallise_spec.rb, which writes signatures into nested classes and modules.

require "runtime_analysis/ruby_parsing"
require "runtime_analysis/query/nodes"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        class Outline < RubyParsing.visitor
          Scope = Struct.new(:node, :namespace?, :lines, :scopes, :extended, :nesting)

          class Scope
            def class_block?
              RubyParsing.kind(node) == :constant_write_node
            end

            def each(&block)
              block.call(self)
              scopes.each { |scope| scope.each(&block) }
            end
          end

          def self.of(tree)
            new.tap { |outline| tree.accept(outline) }.top
          end

          attr_reader :top

          def initialize
            super()
            @top = Scope.new(nil, true, [], [], nil, [])
            @open = [@top]
            @blocks_already_opened = Set.new
          end

          def visit_class_node(node)
            within(node, true) { super }
          end

          def visit_module_node(node)
            within(node, true) { super }
          end

          def visit_singleton_class_node(node)
            within(node, false) { super }
          end

          def visit_constant_write_node(node)
            Nodes.class_block?(node) ? body(node, node.value.block, true) { super } : super
          end

          def visit_def_node(node)
            @open.last.lines << node.start_line
          end

          def visit_call_node(node)
            note(node) if node.receiver.nil?
            Nodes.class_methods_block?(node) ? body(node, node.block, false) { super } : super
          end

          def visit_block_node(node)
            @blocks_already_opened.include?(node) ? super : within(nil, false) { super }
          end

          private

          def note(node)
            scope = @open.last
            scope.lines << node.start_line
            scope.extended ||= extends_sig?(node)
          end

          def body(node, block, namespace, &)
            @blocks_already_opened << block
            within(node, namespace, &)
          end

          def within(node, namespace)
            scope = Scope.new(node, namespace, [], [], false, nesting(node, namespace))
            declaring_scope(namespace).scopes << scope
            @open << scope
            yield
            @open.pop
          end

          def declaring_scope(namespace)
            namespace ? @open.reverse.find { |scope| scope.namespace? && !scope.class_block? } : @open.last
          end

          def nesting(node, namespace)
            around = @open.last.nesting
            return around unless namespace && RubyParsing.kind(node) != :constant_write_node

            [qualified(node.constant_path.slice, around.at(0)), *around]
          end

          def qualified(written, outer)
            written.start_with?("::") ? written.delete_prefix("::") : [outer, written].compact.join("::")
          end

          def extends_sig?(node)
            node.name == :extend && node.arguments&.arguments&.first&.slice == "T::Sig"
          end
        end
      end
    end
  end
end
