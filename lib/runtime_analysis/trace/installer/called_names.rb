# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"

module RuntimeAnalysis
  module Trace
    class Installer
      class CalledNames < RubyParsing.visitor
        def self.in(directories)
          files = directories.flat_map { |directory| Dir.glob(File.join(directory, "**", "*.rb")) }
          files.each_with_object(new) { |file, names| names.read(file) }.found
        end

        def found = @found ||= Set.new

        def read(file)
          RubyParsing.tree_of_file(file).accept(self)
        rescue SystemCallError
          nil
        end

        def visit_call_node(node)
          found << node.name
          super
        end

        def visit_symbol_node(node)
          found << node.unescaped.to_sym
        end
      end
    end
  end
end
