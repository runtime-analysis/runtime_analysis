# frozen_string_literal: true

require "runtime_analysis/query/tools/base"
require_relative "unknown_method"

module RuntimeAnalysis
  module Query
    module Tools
      module MethodLookup
        module_function

        def resolve(graph, typed)
          return typed if exact?(graph, typed)

          candidates = by_name(graph, typed)
          return candidates.first if candidates.size == 1

          raise UnknownMethod, message_for(typed, candidates)
        end

        def exact?(graph, typed)
          graph.method(typed)
        end

        def by_name(graph, name)
          graph.methods.map(&:identity).select { |identity| identity.end_with?("##{name}", ".#{name}") }
        end

        def message_for(typed, candidates)
          return "no recorded method matches #{typed}" if candidates.empty?

          "#{typed} is ambiguous: #{candidates.sort.join(", ")}"
        end
      end
    end
  end
end
