# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"

module RuntimeAnalysis
  module Trace
    module Mechanism
      class FrameReaders
        MENTION = /\b(?:caller|caller_locations|of_caller)\b|\buplevel:/
        METHOD_LIKE = %i[def_node block_node lambda_node].freeze

        def initialize
          @mentions = {}
          @methods = {}
        end

        def reads_caller?(file, line)
          return false unless file && line && mentions?(file)

          !RubyParsing.available? || method_mentions?(file, line)
        end

        private

        def method_mentions?(file, line)
          node = smallest_method_at(file, line)
          node ? MENTION.match?(node.slice) : false
        end

        def mentions?(file)
          @mentions.fetch(file) { @mentions[file] = File.file?(file) && MENTION.match?(File.read(file)) }
        end

        def methods_in(file)
          @methods.fetch(file) do
            found = []
            each_node(RubyParsing.tree_of_file(file)) { |node| found << node if method_like?(node) }
            @methods[file] = found
          end
        end

        def smallest_method_at(file, line)
          methods_in(file).reverse_each.find { |node| covers?(node, line) }
        end

        def each_node(node, &block)
          yield node
          node.compact_child_nodes.each { |child| each_node(child, &block) }
        end

        def method_like?(node)
          METHOD_LIKE.include?(node.type)
        end

        def covers?(node, line)
          node.start_line <= line && line <= node.end_line
        end
      end
    end
  end
end
