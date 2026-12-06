# frozen_string_literal: true

require_relative "document"
require_relative "paint"

module RuntimeAnalysis
  module Query
    module Report
      class TextRenderer
        MARKS = { error: ["✗", %i[bold red]], warning: ["⚠", %i[yellow]], hint: ["·", %i[dim]],
                  info: ["·", %i[dim]] }.freeze
        RENDERERS = { Text => :text, Outline => :text, Table => :table, List => :list, Finding => :finding }.freeze
        NOTE = "· "

        def self.render(document, paint = Paint.new(false))
          new(paint).render(document)
        end

        def initialize(paint)
          @paint = paint
        end

        def render(document)
          lines = heading(document)
          document.blocks.each { |block| lines.concat(__send__(RENDERERS.fetch(block.class), block)) }
          "#{lines.join("\n")}\n"
        end

        private

        def heading(document)
          summary = document.summary && @paint.call("#{NOTE}#{document.summary}", :dim)
          [@paint.call(document.title, :bold), summary].compact
        end

        def text(block)
          block.lines.map { |line| line.start_with?(NOTE) ? @paint.call(line, :dim) : line }
        end

        def list(block)
          block.items.map { |item| "- #{item}" }
        end

        def table(block)
          widths = column_widths(block)
          rows = block.header ? [header(block, widths)] : []
          rows + block.rows.map { |row| "  #{cells(row, widths).join("  ").rstrip}" }
        end

        def header(block, widths)
          names = block.columns.zip(widths).map { |column, width| column.fetch(:name).ljust(width) }
          @paint.call("  #{names.join("  ").rstrip}", :bold)
        end

        def column_widths(block)
          block.columns.each_with_index.map { |column, index| column_width(block, column, index) }
        end

        def column_width(block, column, index)
          texts = block.rows.map { |row| cell_text(row.at(index)) }
          texts << column.fetch(:name) if block.header
          texts.map(&:size).max
        end

        def cell_text(cell)
          cell.is_a?(Numeric) ? format_number(cell) : cell.to_s
        end

        def cells(row, widths)
          row.zip(widths).map do |cell, width|
            cell.is_a?(Numeric) ? cell_text(cell).rjust(width) : cell_text(cell).ljust(width)
          end
        end

        def format_number(number)
          number.to_s.reverse.scan(/\d{1,3}/).join(",").reverse
        end

        def finding(block)
          mark, styles = MARKS.fetch(block.severity)
          ["#{@paint.call(mark, *styles)} #{block.message}", *finding_body(block)]
        end

        def finding_body(block)
          [place(block), *block.detail, *trail(block), fix(block)].compact.map { |line| "  #{line}" }
        end

        def place(block)
          block.location && @paint.call(block.location, :cyan)
        end

        def trail(block)
          block.related.map { |place| @paint.call("↳ #{place.message}  #{place.location}", :dim) }
        end

        def fix(block)
          block.fix && @paint.call("→ #{block.fix}", :green)
        end
      end
    end
  end
end
