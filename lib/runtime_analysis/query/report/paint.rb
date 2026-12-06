# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Report
      class Paint
        CODES = { bold: 1, dim: 2, red: 31, green: 32, yellow: 33, cyan: 36 }.freeze
        CODED = /\e\[[\d;]*m/

        def self.for(io, env = ENV)
          new(io.tty? && !env.key?("NO_COLOR"))
        end

        def self.strip(text)
          text.gsub(CODED, "")
        end

        def initialize(enabled)
          @enabled = enabled
        end

        def show(text)
          @enabled ? text : Paint.strip(text)
        end

        def call(text, *styles)
          return text unless @enabled && styles.any?

          "\e[#{styles.map { |style| CODES.fetch(style) }.join(";")}m#{text}\e[0m"
        end
      end
    end
  end
end
