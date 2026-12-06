# frozen_string_literal: true

require_relative "reading"

module RuntimeAnalysis
  module Query
    module Index
      class Graph
        Method = Struct.new(:identity, :klass, :name, :class_method, :file, :line, keyword_init: true)

        class Method
          def location = line ? "#{file}:#{line}" : file
        end

        Edge = Struct.new(:caller, :callee, :nodes, keyword_init: true)

        class Edge
          def count = nodes.size
          def call_sites = nodes.group_by { |node| "#{node.call.call_file}:#{node.call.call_line}" }
          def spec_count = nodes.count { |node| node.tree.spec? }
          def run_count = nodes.count { |node| node.tree.run? }
        end

        module Neighbours
          def callers_of(identity)
            edges_from(nodes_of(identity).group_by { |node| node.container.identity }, callee: identity)
          end

          def callees_of(identity)
            children = nodes_of(identity).flat_map(&:children)
            edges_from(children.group_by(&:method_identity), caller: identity)
          end

          def edges_by(identity, &label)
            edges_from(nodes_of(identity).group_by(&label), callee: identity).values
          end

          private

          def edges_from(grouped, caller: nil, callee: nil)
            grouped.to_h do |identity, nodes|
              [identity, Edge.new(caller: caller || identity, callee: callee || identity, nodes: nodes)]
            end
          end
        end

        include Neighbours

        attr_reader :recording, :trees

        def self.load(dir)
          new(Reading.load(dir))
        end

        def self.neighbours = Neighbours
        def self.method_entry(**) = Method.new(**)

        def initialize(recording)
          @recording = recording
          @trees = recording.trees
          index!
        end

        def methods
          @methods.values
        end

        def method(identity)
          @methods[identity]
        end

        def nodes_of(identity)
          @nodes_by_method.fetch(identity, [])
        end

        def edges
          @edges ||= trees.flat_map(&:nodes).group_by { |node| [node.container.identity, node.method_identity] }
                          .map { |(from, to), nodes| Edge.new(caller: from, callee: to, nodes: nodes) }
        end

        def spec_trees = trees.select(&:spec?)
        def run_trees = trees.select(&:run?)

        def inspect = "#<#{self.class} #{methods.size} methods, #{edges.size} edges>"

        private

        def index!
          @methods = {}
          @nodes_by_method = Hash.new { |hash, key| hash[key] = [] }
          trees.each { |tree| tree.nodes.each { |node| index_node(tree, node) } }
        end

        def index_node(tree, node)
          node.tree = tree
          @methods[node.method_identity] ||= method_from(node.callee)
          @nodes_by_method[node.method_identity] << node
        end

        def method_from(frame)
          Method.new(identity: frame.identity, klass: frame.klass, name: frame.name,
                     class_method: frame.class_method, file: frame.file, line: frame.line)
        end
      end
    end
  end
end
