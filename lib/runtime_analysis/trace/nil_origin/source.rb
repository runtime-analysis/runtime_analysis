# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"

module RuntimeAnalysis
  module Trace
    class NilOrigin
      class Source
        MOST_FILES = 6
        MOST_BYTES = 256 * 1024
        READERS = %i[attr_reader attr_accessor attr].freeze
        WRITERS = %i[attr_writer attr_accessor].freeze
        WRITES = RubyParsing.kinds(:instance_variable_write_node, :instance_variable_or_write_node,
                                   :instance_variable_and_write_node, :instance_variable_operator_write_node,
                                   :instance_variable_target_node)

        LITERALS = RubyParsing.kinds(:string_node, :symbol_node, :integer_node, :float_node, :true_node,
                                     :false_node, :array_node, :hash_node)

        CONTAINERS = RubyParsing.kinds(:class_node, :module_node)

        Param = Struct.new(:name, :keyword, :index, :default_nil)

        Assigned = Struct.new(:ivar, :line, :param, :nil_literal, :always, :shape)

        class Assignments
          def initialize(method, under)
            @method = method
            @under = under
            @params = parameters
            @top = Source.statements(method)
          end

          def param(name) = @params[name.to_sym]

          def at(index) = @params.each_value.find { |param| param.index == index }

          def all
            @under.select { |node| WRITES.include?(RubyParsing.kind(node)) }.map { |node| assigned(node) }
          end

          private

          def assigned(node)
            value = node.value if RubyParsing.kind(node) == :instance_variable_write_node
            line = node.start_line
            Assigned.new(node.name.to_s, line, from(value), RubyParsing.nil_literal?(value),
                         always?(node, value, line), Shape.of(value))
          end

          def always?(node, value, line)
            !value.nil? && @top.include?(node) && !returns_before?(line)
          end

          def from(value)
            @params[value.name] if RubyParsing.kind(value) == :local_variable_read_node
          end

          def returns_before?(line)
            @under.any? { |inner| RubyParsing.kind(inner) == :return_node && inner.start_line < line }
          end

          def parameters
            list = @method.parameters or return {}
            (positionals(list) + list.keywords.map { |param| keyword(param) }).to_h { |param| [param.name, param] }
          end

          def positionals(list)
            [*list.requireds, *list.optionals].each_with_index.filter_map { |param, index| positional(param, index) }
          end

          def positional(param, index)
            Param.new(param.name, false, index, default_nil?(param)) if param.respond_to?(:name)
          end

          def keyword(param)
            Param.new(param.name, true, nil, default_nil?(param))
          end

          def default_nil?(param)
            return unless param.respond_to?(:value)
            return true if RubyParsing.nil_literal?(param.value)

            false if LITERALS.include?(RubyParsing.kind(param.value))
          end
        end

        module Shape
          module_function

          def of(node)
            case RubyParsing.kind(node)
            when :nil_node then [:nil]
            when :call_node then [:call, node.name.to_s, of(node.receiver), *(:safe if node.safe_navigation?)]
            else variable(node)
            end
          end

          def variable(node)
            case RubyParsing.kind(node)
            when :instance_variable_read_node then [:ivar, node.name.to_s]
            when :local_variable_read_node then [:local, node.name.to_s]
            when :constant_read_node, :constant_path_node then [:constant]
            end
          end

          def symbols(call)
            call.arguments&.arguments.to_a.select { |argument| RubyParsing.symbol?(argument) }.map(&:unescaped)
          end

          def definition?(node, line, name)
            case RubyParsing.kind(node)
            when :def_node then node.name == name && node.start_line == line
            when :call_node then attr?(node) && (node.start_line..node.end_line).cover?(line)
            end
          end

          def attr?(node)
            node.receiver.nil? && (READERS | WRITERS).include?(node.name)
          end

          def callback?(node)
            RubyParsing.call?(node) && node.receiver.nil? && node.name.match?(/\A(?:before|after|around)_/)
          end

          def argument(call, param)
            arguments = call.arguments&.arguments.to_a
            param.keyword ? keyword(arguments, param.name.to_s) : arguments.at(param.index)
          end

          def keyword(arguments, name)
            passed = arguments.select { |each| RubyParsing.keyword_hash?(each) }.flat_map(&:elements)
            passed.find { |pair| named?(pair, name) }&.value
          end

          def named?(pair, name)
            RubyParsing.pair?(pair) && RubyParsing.symbol?(pair.key) && pair.key.unescaped == name
          end
        end

        module Written
          module_function

          def in(node, klass, scope = [])
            node.compact_child_nodes.flat_map do |child|
              inner = container?(child) ? [*scope, child.constant_path.slice] : scope
              inner.join("::") == klass ? own(child) : self.in(child, klass, inner)
            end
          end

          def own(node)
            node.compact_child_nodes.reject { |child| container?(child) }.flat_map do |child|
              RubyParsing.definition?(child) ? child : own(child)
            end
          end

          def container?(node) = CONTAINERS.include?(RubyParsing.kind(node))
        end

        class Files
          def initialize
            @read = {}
          end

          def nodes(file)
            return [] unless file

            @read.fetch(file) { @read[file] = @read.size < MOST_FILES ? read(file) : [] }
          end

          def self.under(node, found = [], inside: false)
            return found unless node

            found << node
            children(node, inside).each { |child| under(child, found, inside: inside) }
            found
          end

          def self.children(node, inside)
            children = node.compact_child_nodes
            inside ? children.reject { |child| RubyParsing.definition?(child) } : children
          end

          private

          def read(file)
            return [] if File.size(file) > MOST_BYTES
            return Files.under(RubyParsing.tree_of_file(file)) if file.end_with?(".rb", ".rake")

            file.end_with?(".erb") ? embedded(File.readlines(file)) : []
          rescue SystemCallError
            []
          end

          def embedded(lines)
            lines.each_with_index.flat_map do |text, at|
              tags = text.scan(/<%(.+?)%>/).flatten
              tags.flat_map { |code| Files.under(RubyParsing.tree_of(code, line: at + 1)) }
            end
          end
        end

        def self.statements(method)
          body = method.body
          RubyParsing.statements?(body) ? body.body : []
        end

        def initialize
          @files = Files.new
          @defined = {}
          @assigned = {}
        end

        def read_by(file, line, name)
          found = defined_at(file, line, name) or return nil
          RubyParsing.definition?(found) ? sole_read(found) : attr_named(found, READERS, name)
        end

        def assigned_in(file, line, name)
          @assigned[[file, line, name]] ||= assignments_at(file, line, name)
        end

        def assignments_at(file, line, name)
          found = defined_at(file, line, name) or return []
          return assignments(found).all if RubyParsing.definition?(found)

          [written_by(found, name.to_s, line)].compact
        end

        def written_by(attr, name, line)
          ivar = attr_named(attr, WRITERS, name.delete_suffix("=")) if name.end_with?("=")
          Assigned.new(ivar, line, Param.new(:value, false, 0), false, true) if ivar
        end

        def receiver_at(file, line, called)
          calls = nodes(file).select { |node| call_at?(node, line, called) }
          Shape.of(calls.first.receiver) if calls.size == 1
        end

        def returned_shape(file, line, name)
          found = defined_at(file, line, name)
          Shape.of(Source.statements(found).last) if RubyParsing.definition?(found)
        end

        def param(file, line, name, local)
          found = defined_at(file, line, name)
          assignments(found).param(local) if RubyParsing.definition?(found)
        end

        def param_at(file, line, name, index)
          found = defined_at(file, line, name)
          assignments(found).at(index) if RubyParsing.definition?(found)
        end

        def assigners(file, klass, ivar)
          nodes(file).first(1).flat_map { |root| Written.in(root, klass) }.filter_map do |method|
            found = assigning(method, ivar)
            [method.name, found.line] if found
          end
        end

        def assigning(method, ivar)
          assignments(method).all.find { |assigned| assigned.ivar == ivar }
        end

        def declared(file, name)
          call = nodes(file).find { |node| Shape.callback?(node) && Shape.symbols(node).include?(name.to_s) }
          [call.start_line, call.slice] if call
        end

        def local_shape(file, line, name, local)
          method = defined_at(file, line, name)
          writes = under(method).select { |node| local_write?(node, local) }
          Shape.of(writes.last&.value)
        end

        def argument_at(file, line, called, param)
          calls = nodes(file).select { |node| RubyParsing.call?(node) && node.name.to_s == called && on?(node, line) }
          Shape.of(Shape.argument(calls.first, param)) if calls.size == 1
        end

        private

        def on?(node, line) = (node.message_loc || node).start_line == line

        def assignments(method) = Assignments.new(method, under(method))

        def defined_at(file, line, name)
          @defined[[file, line, name]] ||= nodes(file).find { |node| Shape.definition?(node, line, name) }
        end

        def attr_named(call, kinds, name)
          "@#{name}" if kinds.include?(call.name) && Shape.symbols(call).include?(name.to_s)
        end

        def sole_read(method)
          body = Source.statements(method)
          body.first.name.to_s if body.size == 1 && RubyParsing.kind(body.first) == :instance_variable_read_node
        end

        def call_at?(node, line, called)
          RubyParsing.call?(node) && node.name.to_s == called && !node.receiver.nil? && on?(node, line)
        end

        def nodes(file) = @files.nodes(file)

        def local_write?(node, local)
          RubyParsing.kind(node) == :local_variable_write_node && node.name.to_s == local
        end

        def under(node) = Files.under(node, inside: true)
      end
    end
  end
end
