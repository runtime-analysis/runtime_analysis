# frozen_string_literal: true

require "json"
require_relative "document"

module RuntimeAnalysis
  module Query
    module Report
      module JsonRenderer
        module_function

        def render(document)
          JSON.pretty_generate(to_h(document))
        end

        def to_h(document)
          { title: document.title, summary: document.summary, blocks: document.blocks.map { |block| block_h(block) } }
        end

        RENDERERS = { Text => :text_h, Outline => :text_h, Table => :table_h, List => :list_h,
                      Finding => :finding_h }.freeze

        def block_h(block)
          public_send(RENDERERS.fetch(block.class), block)
        end

        def text_h(block)
          { type: "text", lines: block.lines }
        end

        def table_h(block)
          { type: "table", columns: block.columns.map { |c| c.fetch(:name) }, rows: block.rows }
        end

        def list_h(block)
          { type: "list", items: block.items }
        end

        def finding_h(block)
          { type: "finding", severity: block.severity, message: block.message, location: block.location&.to_h,
            detail: block.detail, fix: block.fix, related: related_h(block) }.compact
        end

        def related_h(block)
          related = block.related.map { |place| { **place.location.to_h, message: place.message } }
          related unless related.empty?
        end
      end
    end
  end
end
