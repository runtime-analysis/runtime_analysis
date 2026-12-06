# frozen_string_literal: true

# no-unit-test: asserted through call_site_logger_spec.rb, which reads back the strings and routes a segment defines.

module RuntimeAnalysis
  module Native
    class CallSiteLogger
      module Definitions
        private

        def define(stream, path)
          parent = path.parent
          return if undefined?(stream, parent) && !define(stream, parent)

          stream.paths[path.id] = taken?(stream) { stream.sink.write(PATH, path_row(stream, path, parent)) }
        end

        def taken?(stream)
          dropped = stream.sink.dropped
          yield
          stream.sink.dropped == dropped
        end

        def undefined?(stream, path)
          path && !stream.paths.at(path.id)
        end

        def path_row(stream, path, parent)
          [path.id, parent&.id || 0, *frame_fields(stream, path.frame),
           intern(stream, path.call_file), int(path.call_line)]
        end

        def frame_fields(stream, (klass, name, file, line, class_method))
          [intern(stream, klass), class_method, intern(stream, name), intern(stream, file), int(line)]
        end

        # hot-path: no lock, which would be taken for every string of every recorded call. One thread
        # owns a stream's dictionary, and an entry is handed to the sink before its id is published.
        def intern(stream, string)
          stream.dict.fetch(string) { intern_new(stream, string) }
        end

        def intern_new(stream, string)
          id = (stream.ids[string] ||= stream.ids.size)
          stream.dict[string] = id if taken?(stream) { stream.sink.define(id, string&.to_s) }
          id
        end
      end
    end
  end
end
