# frozen_string_literal: true

require_relative "ruby_parsing/packages"

module RuntimeAnalysis
  module RubyParsing
    CONSTANTS = %i[constant_read_node constant_path_node].freeze
    DYNAMIC_PART = :DynamicPartsInConstantPathError
    PRISM_1_UNWRITTEN_PART = :MissingNodesInConstantPathError
    PRISM_2_UNWRITTEN_PART = :ErrorRecoveryNodesInConstantPathError
    UNREADABLE_PATHS = [DYNAMIC_PART, PRISM_1_UNWRITTEN_PART, PRISM_2_UNWRITTEN_PART].freeze

    class << self
      def available?
        defined?(Prism) ? true : chosen? && require("prism")
      end

      def tree_of(text, **) = parser.parse(text, **).value

      def tree_of_file(path) = parser.parse_file(path).value

      def errors_in(text) = parser.parse(text).errors

      def visitor = parser.const_get(:Visitor)

      def kind(node) = node&.type

      def kinds(*names)
        unknown = names.reject { |name| kind?(name) }
        raise ArgumentError, "no kind of node: #{unknown.join(", ")}" unless unknown.empty?

        names.freeze
      end

      def by_kind(table)
        kinds(*table.keys)
        table.freeze
      end

      def call?(node) = kind(node) == :call_node

      def definition?(node) = kind(node) == :def_node

      def symbol?(node) = kind(node) == :symbol_node

      def block?(node) = kind(node) == :block_node

      def statements?(node) = kind(node) == :statements_node

      def array?(node) = kind(node) == :array_node

      def self?(node) = kind(node) == :self_node

      def nil_literal?(node) = kind(node) == :nil_node

      def keyword_hash?(node) = kind(node) == :keyword_hash_node

      def pair?(node) = kind(node) == :assoc_node

      def constant?(node) = CONSTANTS.include?(kind(node))

      def bare_call?(node, names)
        call?(node) && node.receiver.nil? && names.include?(node.name)
      end

      def full_name(node)
        node.full_name if constant?(node)
      rescue *unreadable_paths
        nil
      end

      def specification(name, version, &) = Packages.specification(name, version, &)

      def specification_at(path) = Packages.specification_at(path)

      private

      def parser
        require "prism" unless defined?(Prism)
        Prism
      end

      def chosen?
        Gem.loaded_specs.key?("prism") || Packages.installed("prism").one?
      end

      def kind?(name)
        constant = name.to_s.split("_").map(&:capitalize).join
        parser.const_defined?(constant, false) && parser.const_get(constant) < Prism::Node
      end

      def unreadable_paths
        path = Prism::ConstantPathNode
        (path.constants & UNREADABLE_PATHS).map { |name| path.const_get(name) }
      end
    end
  end
end
