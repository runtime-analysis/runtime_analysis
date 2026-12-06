# frozen_string_literal: true

# no-unit-test: asserted through ../static_spec.rb, whose Changes and #changed_methods examples drive it.

require "open3"
require_relative "change_set"
require "runtime_analysis/platform"

module RuntimeAnalysis
  module Query
    module Index
      class Static
        module Changes
          HUNK = /\A@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@/
          FILE = /\A\+\+\+ (.+)\z/
          GIT_DIFF = %w[git diff -U0 --no-prefix --relative].freeze
          ADVICE = "--since needs git, and a repository that has the ref. A shallow clone may not have it: " \
                   "fetch the full history (on GitHub Actions, fetch-depth: 0 for actions/checkout)."

          class Unreadable < ArgumentError
            def initialize(ref, reason)
              super("git could not diff against #{ref}: #{reason}\n#{ADVICE}")
            end
          end

          module_function

          def since(ref, root:, methods:, spec_dirs:)
            hunks = parse(diff(ref, root))
            ChangeSet.new(methods: touched(hunks, methods), spec_files: spec_files(hunks, spec_dirs))
          end

          def diff(ref, root)
            out, said, status = Open3.capture3(*GIT_DIFF, ref, "--", chdir: root)
            return out.lines(chomp: true) if status.success?

            raise Unreadable.new(ref, "#{first_line_before_gits_usage(said)} (exit status #{status.exitstatus})")
          rescue SystemCallError => e
            raise Unreadable.new(ref, e)
          end

          def first_line_before_gits_usage(said)
            said[/.+/]
          end

          def parse(lines)
            file = nil
            lines.filter_map do |line|
              file = Regexp.last_match(1) if line.match(FILE)
              hunk(file, line)
            end
          end

          def hunk(file, line)
            match = HUNK.match(line) or return
            start = Integer(match[1])
            [file, start, start + at_least_one_line(match[2]) - 1]
          end

          def at_least_one_line(count)
            [count.to_i, 1].max
          end

          def touched(hunks, methods)
            methods.select { |method| hunks.any? { |file, from, to| method.file == file && method.covers?(from, to) } }
                   .map(&:identity).uniq
          end

          def spec_files(hunks, spec_dirs)
            hunks.map(&:first).uniq.select { |file| spec?(file, spec_dirs) }
          end

          def spec?(file, spec_dirs)
            SPEC_FILE.match?(file) || spec_dirs.any? { |dir| file.start_with?("#{dir}/") }
          end
        end
      end
    end
  end
end
