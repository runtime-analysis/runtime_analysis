# frozen_string_literal: true

module RuntimeAnalysis
  module Trace
    class Installer
      class Registry
        GONE = [nil, false, nil, nil, nil, false, nil, false].freeze
        FILE = 2
        DEPTH = 4
        KEYWORDS_AS_HASH = 5
        SALT = 6
        PROBED = 7

        def self.after(earlier)
          new(first: earlier ? earlier.size : 0)
        end

        def initialize(first: 0)
          @ids = {}
          @entries = Array.new(first, GONE)
        end

        def size = @entries.size

        def register(target, name, class_method:, file:, line:)
          entry = [name, class_method, file, line, nil, false, nil, false]
          id = @ids[[target, name]]
          return replace(id, entry) if id

          add([target, name], entry)
        end

        def limit(id, depth)
          fetch(id)[DEPTH] = depth
        end

        def keywords_as_hash(id)
          fetch(id)[KEYWORDS_AS_HASH] = true
        end

        def probe(id)
          fetch(id)[PROBED] = true
        end

        def probed?(id) = fetch(id).fetch(PROBED)

        def salt(id, value)
          fetch(id)[SALT] = value
        end

        def fetch(id)
          @entries.at(id)
        end

        def site(target, name)
          id = @ids[[target, name]]
          fetch(id)[FILE, 2] if id
        end

        def files
          @entries.filter_map { |entry| entry.fetch(FILE) }.uniq
        end

        private

        def replace(id, entry)
          @entries[id] = entry
          id
        end

        def add(key, entry)
          @entries << entry
          @ids[key] = size - 1
        end
      end
    end
  end
end
