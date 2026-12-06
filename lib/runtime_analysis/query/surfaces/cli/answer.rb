# frozen_string_literal: true

# no-unit-test: asserted through cli_spec.rb, which runs tools and reads what is printed.

module RuntimeAnalysis
  module Query
    module Surfaces
      class Cli
        class Answer
          def initialize(out, paint)
            @out = out
            @paint = paint
          end

          def call(tool, graph, line)
            document = tool.new(graph, project: Project.new(line.root)).call(**line.arguments)
            show(document.top(line.top), line.json?)
            document.errors? ? 1 : 0
          end

          private

          def show(shown, json)
            return @out.print(Report.json(shown)) if json

            @out.print(Report.text(shown, @paint))
          end
        end
      end
    end
  end
end
