# frozen_string_literal: true

require_relative "index/graph"
require_relative "index/graph_cache"
require_relative "index/shapes"
require_relative "index/source_named_graph"
require_relative "index/signatures"
require_relative "index/static"

module RuntimeAnalysis
  module Query
    module Index
      MAIN = "(main)"

      def self.load(dir) = Graph.load(dir)
      def self.cache = GraphCache.new
      def self.shapes(graph, classes_only: false) = Shapes.new(graph, messages: !classes_only)
      def self.shape(**) = Shapes.shape(**)
      def self.segments(dir) = Reading.segments(dir)

      def self.named(graph, project, declared: nil) = SourceNamedGraph.new(graph, project, declared: declared)

      def self.as_named(graph, project) = SourceNamedGraph.over(graph, project)

      def self.declared(root) = Signatures.declared_in(root)

      def self.static(project) = Static.new(project)

      def self.source(text) = Static.source(text)
    end
  end
end
