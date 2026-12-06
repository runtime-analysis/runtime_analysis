# frozen_string_literal: true

require "forwardable"
require_relative "graph"
require_relative "static"
require_relative "signatures"

module RuntimeAnalysis
  module Query
    module Index
      class SourceNamedGraph
        extend Forwardable
        include Graph.neighbours

        DECLARABLE = /\A[A-Z]/

        def_delegators :@graph, :recording, :trees, :methods, :edges, :spec_trees, :run_trees

        def self.over(graph, project)
          graph.instance_of?(self) ? graph : new(graph, project)
        end

        def initialize(graph, project, static: nil, declared: nil)
          @graph = graph
          @project = project
          @static = static
          @declared = declared
        end

        def signatures
          declared.signatures
        end

        def declarations
          declared.declarations
        end

        def static
          @static ||= Static.new(@project)
        end

        def method(identity)
          @graph.method(identity) || declared_method(identity)
        end

        def nodes_of(identity)
          recorded(identity).flat_map { |name| @graph.nodes_of(name) }
        end

        private

        def declared
          @declared ||= Signatures.declared_in(@project.root, code: static.code_dirs)
        end

        def recorded(identity)
          declared = declaration(identity)
          [identity, *(recorded_as(declared).map(&:identity) if declared)].uniq
        end

        def declaration(identity)
          static.method(identity) if DECLARABLE.match?(identity)
        end

        def declared_method(identity)
          declared = declaration(identity)
          found = declared && recorded_as(declared).first
          return nil unless found

          Graph.method_entry(identity: identity, klass: declared.klass, name: declared.name,
                             class_method: declared.class_method, file: found.file, line: found.line)
        end

        def recorded_as(declared)
          recorded_at.fetch([declared.file, declared.line], []).select { |method| method.name == declared.name }
        end

        def recorded_at
          @recorded_at ||= methods.group_by { |method| [@project.relative(method.file), method.line] }
        end
      end
    end
  end
end
