# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Tools
      module Namespaces
        LAYERS = %w[models controllers services jobs mailers helpers channels views].freeze
        ROOTS = %w[app lib].freeze

        module_function

        def of(klass, file, project)
          return klass.split("::").first if klass.include?("::")

          from_path(project.relative(file))
        end

        def from_path(path)
          segments = path.sub(/\.rb\z/, "").split("/")
          segments.shift if ROOTS.include?(segments.first)
          segments.shift if segments.size > 1 && LAYERS.include?(segments.first)
          segments.first
        end

        def rule
          "a namespace is a class's leading module, or for a top-level class the file's first path segment after " \
            "app/<layer>/"
        end

        def same?(one, other)
          one.casecmp?(other)
        end
      end
    end
  end
end
