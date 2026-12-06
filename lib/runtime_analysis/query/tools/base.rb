# frozen_string_literal: true

# no-unit-test: tools_spec.rb

require "runtime_analysis/query/report"
require "runtime_analysis/query/project"
require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Tools
      class Base
        class << self
          attr_reader :tool_name, :description

          def tool(name, description)
            @tool_name = name
            @description = description
            Tools.register(self)
          end

          def argument(name, description, type: :string, required: false, positional: false)
            arguments << Argument.new(name: name, type: type, required: required, description: description,
                                      positional: positional)
          end

          def arguments
            @arguments ||= []
          end

          def positional
            arguments.find(&:positional)
          end
        end

        attr_reader :graph, :project

        def initialize(graph, project: Project.new)
          @graph = Index.as_named(graph, project)
          @project = project
        end

        def static
          graph.static
        end

        private

        def document(title, summary = nil)
          Report.document(title: title, summary: summary)
        end

        def relative(path)
          project.relative(path)
        end

        def site(node)
          "#{relative(node.call.call_file)}:#{node.call.call_line}"
        end

        def caller_label(node)
          node.container.main? ? relative(node.call.call_file) : node.container.identity
        end

        def caller_edges(identity)
          graph.edges_by(identity) { |node| caller_label(node) }
        end

        def parameter_names(identity)
          method = static.method(identity)
          method ? method.params.select { |_, kind| %i[req opt].include?(kind) }.map(&:first) : []
        end

        def runs_phrase(count)
          plural(count, "recorded run")
        end

        def plural(count, noun)
          "#{count} #{noun}#{"s" unless count == 1}"
        end
      end
    end
  end
end

require "runtime_analysis/query/tools"
