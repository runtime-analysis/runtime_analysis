# frozen_string_literal: true

require "runtime_analysis/query/tools/base"
require_relative "method_lookup"
require "runtime_analysis/query/tools/origins"

module RuntimeAnalysis
  module Query
    module Tools
      class WhoActuallyAnswered < Base
        tool "who_actually_answered", "Which classes received the message at a call site, from real runs."
        argument :target, "A call site as file:line, or a method to list its call sites",
                 required: true, positional: true

        SITE = /\A(.+):(\d+)\z/

        def call(target:)
          match = SITE.match(target)
          match ? at_site(match[1], match[2].to_i) : sites_of(MethodLookup.resolve(graph, target))
        end

        private

        def at_site(file, line)
          doc = document(project.source_line(file, line) || "#{file}:#{line}", "#{file}:#{line}")
          nodes = nodes_at(file, line)
          doc.table(columns, answer_rows(nodes), header: true)
          never(unplaced(doc, nodes), nodes)
        end

        def unplaced(doc, nodes)
          unknown = Origins.split(nodes).last
          unknown.zero? ? doc : doc.text("#{Origins.unplaced(unknown, "call")}, counted in neither column")
        end

        def never(doc, nodes)
          never = never_answered(nodes)
          never.empty? ? doc : doc.text("never answered here    #{never.join(", ")}")
        end

        def never_answered(nodes)
          return [] if nodes.empty?

          static.implementers_of(nodes.first.callee.name).sort - answered(nodes)
        end

        def answered(nodes)
          nodes.map { |node| node.callee.klass }
        end

        def columns
          [{ name: "answered by" }, { name: "app runs" }, { name: "spec calls" }]
        end

        def nodes_at(file, line)
          graph.trees.flat_map(&:nodes).select do |node|
            relative(node.call.call_file) == file && node.call.call_line == line
          end
        end

        def answer_rows(nodes)
          rows = nodes.group_by(&:method_identity).map { |identity, group| answer_row(identity, group) }
          rows.sort_by.with_index { |(_, run, spec), recorded| [-run, -spec, recorded] }
        end

        def answer_row(identity, group)
          spec, run = Origins.split(group)
          [identity, run, spec]
        end

        def sites_of(identity)
          doc = document(identity, "call sites; ask again with one of them")
          doc.table([{ name: "site" }, { name: "calls" }], site_rows(identity).sort_by { |_, calls| -calls })
        end

        def site_rows(identity)
          graph.nodes_of(identity).group_by { |node| site(node) }.map { |at, group| [at, group.size] }
        end
      end
    end
  end
end
