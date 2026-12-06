# frozen_string_literal: true

require_relative "report/location"
require_relative "report/related"
require_relative "report/document"
require_relative "report/paint"
require_relative "report/text_renderer"
require_relative "report/json_renderer"

module RuntimeAnalysis
  module Query
    module Report
      TOP = 30
      SEVERITIES = %i[error warning hint info].freeze

      class << self
        def top = TOP

        def document(title:, summary: nil) = Document.new(title: title, summary: summary)

        def location(file:, line: nil) = Location.new(file: file, line: line)

        def related(location:, message:) = Related.new(location: location, message: message)

        def text(document, paint = Paint.new(false)) = TextRenderer.render(document, paint)

        def json(document) = JsonRenderer.render(document)

        def to_h(document) = JsonRenderer.to_h(document)

        def paint(out) = Paint.for(out)
      end
    end
  end
end
