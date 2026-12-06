# frozen_string_literal: true

require_relative "text"
require_relative "outline"
require_relative "table"
require_relative "list"
require_relative "finding"

module RuntimeAnalysis
  module Query
    module Report
      class Document
        attr_reader :title, :summary, :blocks

        def initialize(title:, summary: nil)
          @title = title
          @summary = summary
          @blocks = []
        end

        def text(*lines)
          push Text.new(lines: lines.flatten)
        end

        def outline(*lines)
          push Outline.new(lines: lines.flatten)
        end

        def table(columns, rows, header: false)
          push Table.new(columns: columns, rows: rows, header: header)
        end

        def list(items)
          push List.new(items: items)
        end

        def finding(**fields)
          severity = fields.fetch(:severity)
          raise ArgumentError, "unknown severity #{severity.inspect}" unless SEVERITIES.include?(severity)

          push Finding.new(detail: [], related: [], **fields)
        end

        def findings
          blocks.grep(Finding)
        end

        def errors?
          findings.any? { |finding| finding.severity == :error }
        end

        def top(count = TOP)
          count == "all" ? self : first(Integer(count))
        end

        def size
          blocks.sum(&:size)
        end

        protected

        def fill(block, count)
          room = count - size
          push block.first(room) if room.positive?
        end

        private

        def first(count)
          return self if size <= count

          cut = Document.new(title: title, summary: summary)
          blocks.each { |block| cut.fill(block, count) }
          cut.text("\u00b7 #{count} of #{size} rows shown. Set top to a number or to all for more.")
        end

        def push(block)
          @blocks << block
          self
        end
      end
    end
  end
end
