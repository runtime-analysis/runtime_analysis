# frozen_string_literal: true

# no-unit-test: asserted through trace/nil_origin/provenance_spec.rb, which records requests and
# reads them through this.

require_relative "rows"

module RuntimeAnalysis
  module Trace
    class NilOrigin
      class Objects
        Made = Struct.new(:tree, :step, :path, :file, :line, :given, :stored, :nil_args, :keywords, :raised)

        def initialize(held)
          @words = held.fetch(:rows)
          @ids = held.fetch(:ids)
          @nil = @ids[NIL]
          @whole = held.fetch(:left_out).zero?
        end

        def whole? = @whole

        def calls_on(object, kind, tree, step)
          @object = object
          @made = {}
          @last = [kind, tree, step]
          Rows.each(@words) { |row_kind, at| last?(row_kind, at) ? break : read(row_kind, at) }
          @made.values
        end

        private

        def last?(kind, at) = [kind, *@words[at + 1, 2]] == @last

        def read(kind, at)
          case kind
          when ROW_CALL then called(at)
          when ROW_KWARGS then keywords(at)
          when ROW_UNWIND then unwound(at)
          end
        end

        def called(at)
          @made[@words[at + 1, 2]] = made_from(row(at)) if @words.fetch(at + 9) == @object
        end

        def row(at) = @words[at, Rows.length(@words.fetch(at))]

        def made_from(row)
          made = Made.new(*row[1, 5], *row[7, 2], nils(Rows.arguments(row, 0).first), {})
          made.file = names.fetch(made.file)
          made
        end

        def unwound(at)
          made = @made[@words[at + 1, 2]] and made.raised = true
        end

        def nils(classes)
          classes.each_index.select { |index| classes.fetch(index) == @nil }
        end

        def keywords(at)
          made = @made[@words[at + 1, 2]] or return
          made.keywords = keyword_nils(*Rows.keywords(row(at)))
        end

        def keyword_nils(classes, _ids, keys)
          names.fetch_values(*keys).zip(classes.map { |klass| klass == @nil }).to_h
        end

        def names
          @names ||= @ids.invert
        end
      end
    end
  end
end
