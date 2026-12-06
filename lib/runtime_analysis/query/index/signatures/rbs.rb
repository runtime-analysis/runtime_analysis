# frozen_string_literal: true

require "json"
require "open3"
require "rbconfig"
require "runtime_analysis/platform"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Rbs
          SIG = "sig"
          LOCK = "rbs_collection.lock.yaml"
          READER = File.expand_path("rbs/project", __dir__)
          PRINT = "puts JSON.generate(RuntimeAnalysis::Query::Index::Signatures::Rbs::Project.table(ARGV.fetch(0)))"
          LOADING = ["-I", Platform.lib, "-r", READER].freeze
          autoload :Project, READER

          module_function

          def read(root)
            stamp(root).empty? ? {} : Project.table(root)
          rescue LoadError
            outside(root)
          rescue StandardError => e
            unreadable(root, e)
          end

          def stamp(root)
            files = Dir.glob(File.join(root, SIG, "**", "*.rbs")) + Dir.glob(File.join(root, LOCK))
            files.sort.map { |file| [file, File.size(file), File.mtime(file)] }
          end

          def outside(root)
            printed, said, status = unbundled { Open3.capture3(RbConfig.ruby, *LOADING, "-e", PRINT, root) }
            status.success? ? passed_on(printed, said) : unreadable(root, said.lines.last.to_s.strip)
          end

          def passed_on(printed, said)
            warn said unless said.empty?
            JSON.parse(printed)
          end

          def unbundled(&)
            defined?(Bundler) ? Bundler.with_unbundled_env(&) : yield
          end

          def unreadable(root, why)
            warn "runtime_analysis: the RBS files of #{root} were not read: #{why}"
            {}
          end
        end
      end
    end
  end
end
