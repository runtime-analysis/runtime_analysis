# frozen_string_literal: true

# no-unit-test: asserted through static_spec.rb, which reads private sections and inline modifiers.

module RuntimeAnalysis
  module Query
    module Index
      class Static
        module Visibility
          private

          def handle_visibility(node)
            args = Nodes.arguments(node)
            scope.visibility = node.name if args.empty?
            args.each { |arg| apply_visibility(node.name, arg) }
          end

          def apply_visibility(visibility, arg)
            case RubyParsing.kind(arg)
            when :def_node then visit_modified_def(arg, visibility)
            when :symbol_node then mark(arg.unescaped, visibility)
            when :array_node then arg.elements.each { |element| apply_visibility(visibility, element) }
            end
          end

          def visit_modified_def(def_node, visibility)
            def_node.accept(self)
            @methods.last.visibility = visibility if @methods.last&.line == def_node.start_line
          end

          def mark(name, visibility)
            @methods.each do |method|
              method.visibility = visibility if method.klass == scope.klass && method.name == name
            end
          end
        end
      end
    end
  end
end
