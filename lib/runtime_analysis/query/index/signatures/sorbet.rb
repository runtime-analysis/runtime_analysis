# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"
require "runtime_analysis/query/nodes"
require_relative "written"
require_relative "sorbet/sig"
require_relative "sorbet/signed"
require_relative "sorbet/table"
require_relative "sorbet/types"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Sorbet
          def self.read(text)
            Visitor.new.tap { |visitor| RubyParsing.tree_of(text).accept(visitor) }.classes
          end

          def self.sig?(node) = Sig.written?(node)

          class Visitor < RubyParsing.visitor
            MIXINS = { include: "ancestors", prepend: "ancestors", extend: "extends" }.freeze
            HANDLERS = { include: :mix, prepend: :mix, extend: :mix, attr_reader: :attributes,
                         attr_accessor: :attributes, const: :field, prop: :field }.freeze
            TOP = { klass: nil, singleton: false }.freeze
            READER = [0, 0, 0, nil].freeze

            def initialize
              super()
              @table = Table.new
              @scopes = []
              @types = {}
            end

            def classes
              @table.classes
            end

            def visit_class_node(node)
              parent = types.read(node.superclass)&.first
              within(node) do |entry|
                entry["superclass"] = parent if parent.instance_of?(String)
                super
              end
            end

            def visit_module_node(node)
              within(node) { super }
            end

            def visit_singleton_class_node(node)
              push(klass, singleton: true) { super } if RubyParsing.self?(node.expression)
            end

            def visit_call_node(node)
              handler = handler_of(node)
              handler ? __send__(handler, node) : super
            end

            def visit_def_node(node)
              sig = taken
              Signed.new(node, sig, types).into(@table, klass, class_method?(node)) if sig && own?(node)
            end

            private

            def handler_of(node)
              return :sign if Sig.written?(node)

              HANDLERS[node.name] if node.receiver.nil?
            end

            def own?(node)
              node.receiver.nil? || RubyParsing.self?(node.receiver)
            end

            def class_method?(node)
              node.receiver ? true : scope.fetch(:singleton)
            end

            def sign(node)
              @pending = Sig.new(node)
            end

            def within(node)
              name = qualified(node)
              push(name, singleton: false) { yield @table.entry(name) } if name
            end

            def push(klass, singleton:)
              @scopes << { klass: klass, singleton: singleton }
              @pending = nil
              yield
              @scopes.pop
            end

            def qualified(node)
              path = RubyParsing.full_name(node.constant_path) or return nil
              klass && !path.start_with?("::") ? "#{klass}::#{path}" : path.delete_prefix("::")
            end

            def scope
              @scopes.last || TOP
            end

            def klass
              scope.fetch(:klass)
            end

            def types
              @types[klass] ||= Types.new(klass)
            end

            def taken
              @pending.tap { @pending = nil }
            end

            def mix(node)
              @table.mixed(klass, scope.fetch(:singleton) ? "extends" : MIXINS.fetch(node.name), constants(node))
            end

            def constants(node)
              arguments(node).map { |each| types.read(each)&.first }.grep(String)
            end

            def attributes(node)
              type = types.read(taken&.result)
              arguments(node).each { |name| reader(name, type) if RubyParsing.symbol?(name) } if type
            end

            def field(node)
              name, written = arguments(node)
              type = types.read(written)
              reader(name, type) if type && RubyParsing.symbol?(name)
            end

            def reader(name, type)
              @table.returns(klass, name.unescaped, [*READER, type], scope.fetch(:singleton))
            end

            def arguments(node)
              Array(node.arguments&.arguments)
            end
          end
        end
      end
    end
  end
end
