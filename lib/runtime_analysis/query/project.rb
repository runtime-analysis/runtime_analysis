# frozen_string_literal: true

require_relative "project/config"

module RuntimeAnalysis
  module Query
    class Project
      SPEC_FILE = /_(spec|test)\.rb\z/

      attr_reader :root

      def self.unreadable_config = Config.unreadable

      def initialize(root = Dir.pwd)
        @root = File.expand_path(root)
      end

      def config = Config.load(root)

      def relative(path)
        path&.delete_prefix("#{root}/")
      end

      def spec_file?(path) = SPEC_FILE.match?(path)

      def source_line(file, line)
        return nil unless line&.positive?

        lines(File.expand_path(file, root))&.fetch(line - 1, nil)&.strip
      end

      private

      def lines(path)
        @lines ||= {}
        @lines[path] ||= (File.readlines(path) if File.exist?(path))
      end
    end
  end
end
