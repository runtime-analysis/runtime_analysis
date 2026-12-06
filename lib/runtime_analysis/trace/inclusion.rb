# frozen_string_literal: true

module RuntimeAnalysis
  module Trace
    class Inclusion
      DEFAULT_DIRECTORIES = %w[app lib].freeze

      def self.default_directories = DEFAULT_DIRECTORIES

      def initialize(included: DEFAULT_DIRECTORIES, excluded: nil, excluded_files: nil, gems: {})
        @included = expand(included)
        @excluded = expand(excluded)
        @excluded_files = expand(excluded_files)
        @gems = gems.transform_keys { |directory| File.expand_path(directory) }
      end

      def gems?
        !@gems.empty?
      end

      def gem_depth(file)
        return nil unless file

        path = File.expand_path(file)
        @gems.find { |directory, _depth| path.start_with?("#{directory}/") }&.last
      end

      def include?(file)
        return false unless file

        path = File.expand_path(file)
        under_any?(@included, path) && !under_any?(@excluded, path) && !@excluded_files.include?(path)
      end

      private

      def expand(paths)
        Array(paths).map { |path| File.expand_path(path) }
      end

      def under_any?(dirs, path)
        dirs.any? { |dir| path == dir || path.start_with?("#{dir}/") }
      end
    end
  end
end
