# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    class Project
      class Config
        FILE = ".ra.yml"

        class Unreadable < ArgumentError; end

        attr_reader :boundaries, :harness

        def self.unreadable = Unreadable

        def self.load(root)
          path = File.join(root, FILE)
          new(File.exist?(path) ? read(path) : {})
        end

        def self.read(path)
          Lists.new(path).read(File.read(path))
        rescue SystemCallError => e
          raise Unreadable, "#{path}: ".concat(e.message)
        end

        def initialize(lists)
          @boundaries = lists.fetch("boundaries", [])
          @harness = lists.fetch("harness", [])
        end

        class Lists
          CODE = /\A(?:"[^"]*"|'[^']*'|[^"'#]|(?<=[^ \t])#)*/
          QUOTED = /\A(["']).*\1\z/
          BRACKETED = /\A\[(.*)\]\z/
          NO_LIST = "expected `key:` or an indented `- item` under one"
          NO_BRACKETS = "expected a list: `- item` lines below the key, or [a, b] beside it"
          MAPPING = "expected a string, not a mapping; quote it if the colon belongs to it"
          UNCLOSED = "a quote is not closed"

          def initialize(path)
            @path = path
            @lists = Hash.new { |all, key| all[key] = [] }
            @key = ""
          end

          def read(source)
            source.each_line.with_index(1) do |raw, number|
              @number = number
              line(uncommented(raw))
            end
            @lists
          end

          private

          def refuse(why)
            raise Config.unreadable, "#{@path}:#{@number}: #{why}"
          end

          def line(line)
            text = line.lstrip
            return if text.empty?

            line == text ? key_line(text) : item(text)
          end

          def key_line(text)
            refuse(NO_LIST) unless text.include?(":")

            name, rest = text.split(":", 2).map(&:strip)
            @lists[name].concat(inline(rest))
            @key = name
          end

          def item(text)
            refuse(NO_LIST) unless !@key.empty? && text.start_with?("- ")

            @lists.fetch(@key) << scalar(text.delete_prefix("- ").lstrip)
          end

          def uncommented(line)
            code = line[CODE]
            refuse(UNCLOSED) unless [nil, "#"].include?(line[code.size])

            code.rstrip
          end

          def inline(rest)
            return [] if rest.empty?

            bracketed(rest).split(",").map(&:strip).reject(&:empty?).map { |part| scalar(part) }
          end

          def bracketed(rest)
            rest[BRACKETED, 1] || refuse(NO_BRACKETS)
          end

          def scalar(text)
            return text[1...-1] if QUOTED.match?(text)

            refuse(MAPPING) if text.include?(": ") || text.end_with?(":")
            text
          end
        end
      end
    end
  end
end
