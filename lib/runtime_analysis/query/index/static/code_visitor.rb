# frozen_string_literal: true

# no-unit-test: exercised through ../static_spec.rb, which drives CodeVisitor directly and the Static
# index built on it.

require "runtime_analysis/ruby_parsing"
require_relative "method"
require_relative "klass"
require "runtime_analysis/query/nodes"
require_relative "params"
require_relative "visibility"

module RuntimeAnalysis
  module Query
    module Index
      class Static
        class CodeVisitor < RubyParsing.visitor
          ATTRS = { attr_reader: [""], attr_writer: ["="], attr_accessor: ["", "="] }.freeze
          VISIBILITIES = %i[public private protected].freeze
          Scope = Struct.new(:klass, :namespace, :singleton, :visibility)

          include Visibility

          attr_reader :methods, :classes

          def initialize(file)
            super()
            @file = file
            @methods = []
            @classes = []
            @scopes = [Scope.new]
          end

          def visit_class_node(node)
            enter(node) { super }
          end

          def visit_module_node(node)
            enter(node) { super }
          end

          def visit_constant_write_node(node)
            return super unless Nodes.class_block?(node)

            within([scope.namespace, node.name].compact.join("::"), node, namespace: scope.namespace) { super }
          end

          def visit_singleton_class_node(node)
            return unless RubyParsing.self?(node.expression)

            singleton { super }
          end

          def visit_def_node(node)
            on_self = RubyParsing.self?(node.receiver)
            add_method(node.name, node, class_method: on_self || scope.singleton) if on_self || node.receiver.nil?
            super
          end

          def visit_call_node(node)
            handle_attr(node) if RubyParsing.bare_call?(node, ATTRS)
            return handle_visibility(node) if RubyParsing.bare_call?(node, VISIBILITIES)
            return singleton { super } if Nodes.class_methods_block?(node)

            super
          end

          private

          def enter(node, &)
            name = qualified_name(node)
            name ? within(name, node, &) : yield
          end

          def within(name, node, namespace: name, &)
            @classes << Klass.new(name: name, file: @file, line: node.start_line)
            push(name, namespace, false, &)
          end

          def singleton(&)
            push(scope.klass, scope.namespace, true, &)
          end

          def push(klass, namespace, singleton)
            @scopes << Scope.new(klass, namespace, singleton, :public)
            yield
            @scopes.pop
          end

          def qualified_name(node)
            path = constant_name(node) or return nil
            outer = scope.namespace
            outer && !path.start_with?("::") ? "#{outer}::#{path}" : path.delete_prefix("::")
          end

          def constant_name(node)
            RubyParsing.full_name(node.constant_path)
          end

          def scope
            @scopes.last
          end

          def add_method(name, node, class_method:)
            return unless scope.klass

            @methods << Method.new(**naming(name, class_method), **placement(node), params: params(node))
          end

          def naming(name, class_method)
            { identity: identity(name, class_method), klass: scope.klass, name: name.to_s,
              class_method: class_method, visibility: scope.visibility }
          end

          def placement(node)
            { file: @file, line: node.start_line, end_line: node.end_line }
          end

          def identity(name, class_method)
            "#{scope.klass}#{class_method ? "." : "#"}#{name}"
          end

          def params(node)
            return [] unless RubyParsing.definition?(node) && node.parameters

            Params.list(node.parameters)
          end

          def handle_attr(node)
            symbols(node).each do |base|
              ATTRS.fetch(node.name).each do |suffix|
                add_method("#{base}#{suffix}", node, class_method: scope.singleton)
              end
            end
          end

          def symbols(node)
            Nodes.arguments(node).select { |argument| RubyParsing.symbol?(argument) }.map(&:unescaped)
          end
        end
      end
    end
  end
end
