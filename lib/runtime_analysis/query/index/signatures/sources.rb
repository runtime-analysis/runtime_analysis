# frozen_string_literal: true

require_relative "rbs"
require_relative "sorbet"
require_relative "written"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        class Sources
          CODE = %w[app lib].freeze
          RBI = %w[sorbet/rbi rbi].freeze
          SPEC = /_(spec|test)\.rb\z/

          def initialize(root, code: CODE, core: Signatures.core)
            @root = root
            @code = code
            @core = core
            @read = {}
          end

          def signatures
            @signatures ||= @core.with(table)
          end

          def declarations
            @declarations ||= Signatures.new(table, {})
          end

          def reread
            @signatures = @declarations = @table = nil
          end

          private

          def table
            @table ||= settled(Layers.merged(rbs, gathered))
          end

          def rbs
            stamp = Rbs.stamp(@root)
            @rbs = [stamp, Rbs.read(@root)] unless @rbs&.first == stamp
            @rbs.last
          end

          def gathered
            @read = files.to_h { |file| [file, current(file)] }
            @read.each_value.with_object({}) { |(_, classes), all| add(all, classes) }
          end

          def settled(table)
            Written.resolved(table, @core.names | table.keys)
          end

          def files
            ruby = @code.flat_map { |dir| Dir.glob(File.join(@root, dir, "**", "*.rb")) }.grep_v(SPEC)
            ruby + RBI.flat_map { |dir| Dir.glob(File.join(@root, dir, "**", "*.rbi")) }
          end

          def current(file)
            stamp = [File.size(file), File.mtime(file)]
            kept = @read[file]
            kept&.first == stamp ? kept : [stamp, read(file)]
          end

          def read(file)
            Sorbet.read(File.read(file))
          rescue StandardError
            {}
          end

          def add(all, classes)
            all.merge!(classes) { |_, declared, entry| Layers.entry(declared, entry) }
          end
        end
      end
    end
  end
end
