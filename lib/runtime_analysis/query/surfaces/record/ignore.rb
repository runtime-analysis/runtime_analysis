# frozen_string_literal: true

require "open3"
require "fileutils"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Record
        class Ignore
          NOT_IGNORED = 1

          def initialize(root, recording, capture: Open3.public_method(:capture2e))
            @root = root
            @recording = recording
            @capture = capture
          end

          def call
            add(exclude) if inside? && shown?
          rescue SystemCallError
            nil
          end

          private

          def inside?
            @recording.start_with?("#{@root}/")
          end

          def pattern
            "/#{@recording.delete_prefix("#{@root}/")}/"
          end

          def shown?
            git("check-ignore", File.join(@recording, "run.json")).last.exitstatus == NOT_IGNORED
          end

          def exclude
            git("rev-parse", "--git-path", "info/exclude").first.rstrip
          end

          def add(file)
            path = File.expand_path(file, @root)
            FileUtils.mkdir_p(File.dirname(path))
            File.write(path, "#{ended(path)}#{pattern}\n")
            file
          end

          def ended(path)
            text = File.exist?(path) ? File.read(path) : ""
            text.empty? || text.end_with?("\n") ? text : "#{text}\n"
          end

          def git(*command)
            @capture.call("git", "-C", @root, *command)
          end
        end
      end
    end
  end
end
