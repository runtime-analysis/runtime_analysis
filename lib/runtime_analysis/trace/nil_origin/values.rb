# frozen_string_literal: true

# no-unit-test: asserted through trace/nil_origin/stored_spec.rb, which resolves receivers by these.

require_relative "rows"

module RuntimeAnalysis
  module Trace
    class NilOrigin
      class Values
        def initialize(held)
          @words = held.fetch(:rows)
          @names = held.fetch(:ids).invert
        end

        def result(call)
          klass, id = call.returned
          [@names.fetch(klass), id]
        end

        def arguments(call)
          classes, ids = Rows.arguments(@words, call.at)
          named(classes).zip(ids)
        end

        def keywords(call)
          row = keywords_row_after(call) or return {}
          classes, ids, names = Rows.keywords(row)
          @names.fetch_values(*names).zip(named(classes).zip(ids)).to_h
        end

        private

        def keywords_row_after(call)
          row = row_at(call.at + row_at(call.at).size)
          row if Rows.kind(row.first) == ROW_KWARGS
        end

        def row_at(at)
          @words[at, Rows.length(@words.fetch(at))]
        end

        def named(classes) = @names.fetch_values(*classes)
      end
    end
  end
end
