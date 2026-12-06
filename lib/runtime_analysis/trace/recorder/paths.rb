# frozen_string_literal: true

module RuntimeAnalysis
  module Trace
    class Recorder
      class Paths
        class Path
          attr_reader :id

          def initialize(table, id)
            @table = table
            @id = id
          end

          def parent = @table.caller_of(id)
          def frame = @table.frame_of(id)
          def call_file = @table.file_of(id)
          def call_line = @table.line_of(id)

          def ==(other)
            other.instance_of?(Path) && other.id == id
          end

          def inspect = "#<#{self.class} #{id}>"
        end

        def initialize
          @published = {}
          @frame_list = Numbered.new
          @file_list = Numbered.new
          @mutex = Mutex.new
          number_from_one
        end

        def [](path_hash)
          number = @published[path_hash]
          Path.new(self, number) if number
        end

        def define(path_hash, parent_hash, frame, loc)
          number = @published[path_hash] ||
                   @mutex.synchronize { @published[path_hash] ||= add(parent_hash, frame, loc) }
          Path.new(self, number)
        end

        def size = @callers.size - 1

        def caller_of(number)
          caller = @callers.fetch(number)
          Path.new(self, caller) unless caller.zero?
        end

        def frame_of(number) = @frame_list[@frames.fetch(number)]
        def file_of(number) = @file_list[@files.fetch(number)]
        def line_of(number) = @lines.fetch(number)

        private

        def number_from_one
          @callers = [nil]
          @frames = [nil]
          @files = [nil]
          @lines = [nil]
        end

        def add(parent_hash, frame, loc)
          @callers << (@published[parent_hash] || 0)
          @frames << @frame_list.number(frame)
          @files << @file_list.number(loc&.path)
          @lines << loc&.lineno
          @callers.size - 1
        end

        class Numbered
          def initialize
            @values = []
            @numbers = {}
          end

          def [](number) = @values.fetch(number)

          def number(value)
            @numbers[value] ||= (@values << value).size - 1
          end
        end
      end
    end
  end
end
