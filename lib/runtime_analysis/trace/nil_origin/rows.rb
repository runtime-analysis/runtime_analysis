# frozen_string_literal: true

# no-unit-test: asserted through every spec that reads a held request, since each reads its rows by these.

require "runtime_analysis/native"

module RuntimeAnalysis
  module Trace
    class NilOrigin
      module Rows
        KIND_BYTE = 0xff
        CALL_FIXED_WORDS = 10
        KEYWORDS_FIXED_WORDS = 7

        module_function

        def kind(word) = word & KIND_BYTE

        def length(word) = word >> ROW_SHIFT

        def each(words, &block)
          at = 0
          words.size.times { at = at < words.size ? row(words, at, &block) : break }
        end

        def row(words, at)
          yield kind(words.fetch(at)), at
          at + length(words.fetch(at))
        end

        def arguments(words, at)
          values = words[(at + CALL_FIXED_WORDS)...(at + length(words.fetch(at)))]
          [values.first(values.size / 2), values.last(values.size / 2)]
        end

        def keywords(row)
          values = row.drop(KEYWORDS_FIXED_WORDS)
          values.each_slice(values.size / 3).to_a
        end
      end
    end
  end
end
