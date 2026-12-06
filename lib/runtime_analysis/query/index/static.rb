# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"
require_relative "static/method"
require_relative "static/code_visitor"
require_relative "static/stub_visitor"
require_relative "static/changes"
require_relative "static/source"

module RuntimeAnalysis
  module Query
    module Index
      class Static
        CODE_DIRS = %w[app lib].freeze
        SPEC_DIRS = %w[spec].freeze
        SPEC_FILE = /_(spec|test)\.rb\z/

        attr_reader :project, :code_dirs, :spec_dirs

        def self.method_entry(**) = Method.new(**)
        def self.source(text) = Source.new(text)

        def initialize(project, code_dirs: CODE_DIRS, spec_dirs: SPEC_DIRS)
          @project = project
          @code_dirs = code_dirs
          @spec_dirs = spec_dirs
        end

        def methods
          @methods ||= code_visitors.flat_map(&:methods)
        end

        def classes
          @classes ||= code_visitors.flat_map(&:classes)
        end

        def method(identity)
          by_identity[identity]
        end

        def public_methods_of(klass)
          methods.select { |method| method.klass == klass && method.public? }
        end

        def implementers_of(message)
          methods.select { |method| method.name == message.delete_prefix("#") && !method.class_method }
                 .map(&:klass).uniq
        end

        def stubs
          @stubs ||= spec_files.flat_map { |file| visit(StubVisitor, file).stubs }
        end

        def changed_methods(since:)
          Changes.since(since, root: project.root, methods: methods, spec_dirs: spec_dirs)
        end

        private

        def by_identity
          @by_identity ||= methods.to_h { |method| [method.identity, method] }
        end

        def code_visitors
          @code_visitors ||= files(code_dirs).grep_v(SPEC_FILE) { |file| visit(CodeVisitor, file) }
        end

        def spec_files
          (files(spec_dirs) + files(code_dirs).grep(SPEC_FILE)).uniq
        end

        def files(dirs)
          paths = dirs.flat_map { |dir| Dir.glob(File.join(project.root, dir, "**", "*.rb")) }
          paths.sort.map { |path| project.relative(path) }
        end

        def visit(visitor_class, file)
          visitor = visitor_class.new(file)
          RubyParsing.tree_of_file(File.join(project.root, file)).accept(visitor)
          visitor
        end
      end
    end
  end
end
