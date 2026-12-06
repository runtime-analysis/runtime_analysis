# frozen_string_literal: true

require_relative "graph"

module RuntimeAnalysis
  module Query
    module Index
      class GraphCache
        Entry = Struct.new(:stamp, :graph)

        def initialize
          @entries = {}
        end

        def load(dir)
          path = File.expand_path(dir)
          stamp = stamp(path)
          entry = @entries[path]
          entry = @entries[path] = Entry.new(stamp, Graph.load(path)) unless entry && entry.stamp == stamp
          entry.graph
        end

        private

        def stamp(dir)
          files = Dir.children(dir).map { |name| File.join(dir, name) }.select { |path| File.file?(path) }
          files.to_h { |path| [path, [File.size(path), File.mtime(path)]] }
        end
      end
    end
  end
end
