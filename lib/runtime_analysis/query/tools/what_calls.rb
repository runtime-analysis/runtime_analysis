# frozen_string_literal: true

require "runtime_analysis/query/tools/base"
require_relative "method_lookup"

module RuntimeAnalysis
  module Query
    module Tools
      class WhatCalls < Base
        tool "what_calls", "Every caller of a method from real runs, with where and how often."
        argument :method, "Method as Klass#name or Klass.name", required: true, positional: true

        DYNAMIC = /\b(public_send|__send__|send|try)\b/

        def call(method:)
          identity = MethodLookup.resolve(graph, method)
          callers = callers_of(identity)
          document(identity, summary(callers)).table(columns, callers.map { |edge| row(edge) })
        end

        private

        def callers_of(identity)
          caller_edges(identity).sort_by { |edge| -edge.count }
        end

        def summary(callers)
          "#{plural(callers.size, "caller")} in #{runs_phrase(run_count(callers))}"
        end

        def columns
          [{ name: "caller" }, { name: "site" }, { name: "calls" }, { name: "note" }]
        end

        def row(edge)
          node = edge.nodes.first
          [edge.caller, site(node), edge.count, note(edge, node)]
        end

        def note(edge, node)
          notes = []
          notes << "via #{dispatch(node)}" if dispatch(node)
          notes << spec_note(edge) if edge.caller.end_with?("_spec.rb")
          notes.join(" \u00b7 ")
        end

        def spec_note(edge)
          own = File.basename(edge.caller) == "#{underscore(graph.method(edge.callee).klass)}_spec.rb"
          own ? "its own spec" : "spec"
        end

        def underscore(klass)
          klass.split("::").last.gsub(/([a-z\d])([A-Z])/, '\1_\2').downcase
        end

        def dispatch(node)
          line = project.source_line(node.call.call_file, node.call.call_line)
          line && line[DYNAMIC]
        end

        def run_count(edges)
          edges.flat_map(&:nodes).map { |node| node.tree.pid }.uniq.size
        end
      end
    end
  end
end
