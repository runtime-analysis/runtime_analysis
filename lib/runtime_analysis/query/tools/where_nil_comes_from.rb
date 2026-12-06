# frozen_string_literal: true

require "runtime_analysis/query/tools/base"
require_relative "method_lookup"
require "runtime_analysis/query/tools/origins"

module RuntimeAnalysis
  module Query
    module Tools
      class WhereNilComesFrom < Base
        tool "where_nil_comes_from",
             "Methods that returned nil and arguments that received it, with the errors that followed."
        argument :method, "Method as Klass#name or Klass.name; omit for the whole app", positional: true

        def call(method: nil)
          return whole_app if method.nil?

          identity = MethodLookup.resolve(graph, method)
          one_method(document(identity, "nil returns and nil arguments"), identity)
        end

        private

        def whole_app
          doc = document("nil across the app", "methods that returned nil, most often first")
          doc.table(columns, app_rows.sort_by { |_, returned, received| [-returned, -received] })
        end

        def app_rows
          rows = graph.methods.map { |method| app_row(method.identity) }
          rows.reject { |_, returned, received| returned.zero? && received.zero? }
        end

        def app_row(identity)
          [identity, nil_returns(identity).size, nil_args(identity).size]
        end

        def columns
          [{ name: "method" }, { name: "nil returns" }, { name: "nil arguments" }]
        end

        def one_method(doc, identity)
          nils = nil_returns(identity)
          nil_summary(doc, identity, nils) if nils.any?
          nil_arguments(doc, identity)
          doc.text("no nil returned or received") if nils.empty? && nil_args(identity).empty?
          doc
        end

        def nil_returns(identity)
          graph.nodes_of(identity).select { |node| node.return_klass == "NilClass" }
        end

        def nil_args(identity)
          graph.nodes_of(identity).select { |node| node.call.args.any? { |arg| arg.klass == "NilClass" } }
        end

        def nil_summary(doc, identity, nils)
          doc.text("#{identity}  returned nil")
          doc.text("  #{share(nils, graph.nodes_of(identity))}")
          unwinds(doc, nils)
          others(doc, graph.nodes_of(identity))
        end

        def share(nils, all)
          spec, run, unknown = Origins.split(nils)
          all_spec, all_run, all_unknown = Origins.split(all)
          placed = "#{run} of #{all_run} app runs \u00b7 #{spec} of #{all_spec} spec calls"
          all_unknown.zero? ? placed : "#{placed} \u00b7 #{unknown} of #{Origins.unplaced(all_unknown, "call")}"
        end

        def unwinds(doc, nils)
          raised = nils.select { |node| node.parent&.raised? }
          raised.group_by { |node| unwind_key(node) }.each do |key, group|
            doc.text(unwind_line(key, group.size, nils.size))
          end
        end

        def unwind_line((klass, caller, at), count, total)
          "  #{count} of #{total} unwound with #{klass} in #{caller} (#{at})"
        end

        def unwind_key(node)
          [node.parent.unwind.klass, node.parent.method_identity, site(node)]
        end

        def others(doc, all)
          classes = all.select(&:returned?).map(&:return_klass).tally.except("NilClass")
          doc.text("  otherwise returned #{Origins.classes(classes)}") if classes.any?
        end

        def nil_arguments(doc, identity)
          nil_args(identity).group_by { |node| positions_with_nil(node) }.each do |positions, nodes|
            labels = positions.map { |position| "arg #{position + 1}" }.join(", ")
            doc.text("#{identity}  received nil at #{labels} in #{plural(nodes.size, "call")}")
          end
        end

        def positions_with_nil(node)
          node.call.args.each_index.select { |index| node.call.args.fetch(index).klass == "NilClass" }
        end
      end
    end
  end
end
