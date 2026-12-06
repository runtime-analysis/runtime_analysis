# frozen_string_literal: true

require "shellwords"
require_relative "setup"
require_relative "record/environment"
require_relative "record/commands"
require_relative "record/ignore"
require_relative "record/question"
require_relative "record/run"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Record
        TESTS = "test"
        LABEL = "record"
        RECORDING = "ra: recording `%<line>s` into %<recording>s"
        SAVED = "ra: saved for `ra record %<name>s`, in %<file>s\n    Change it with: ra record %<name>s -- <command>"
        IGNORED = "ra: git ignores %<recording>s here from now on, through %<file>s, which is never committed"
        RECORDED = "ra: recorded. `ra tools` lists what you can ask about it."
        NOTHING = "ra: nothing was recorded. No Ruby program the command started loaded code from app or lib."
        CONFIGURED = "ra: nothing new in %<recording>s. This project's own configuration decides what it records."
        USAGE = <<~TEXT
          Usage: ra record [name] [-- command]

          Runs one of the project's commands with recording on, in a project that has not added the gem.
            ra record                 the tests, asking once which command runs them
            ra record dev             the server, asked for the same way
            ra record dev -- bin/dev  saves the command for a name, and runs it
            ra record -- <command>    runs a command once and saves nothing
        TEXT

        def self.command(argv, line, out)
          command = after_dashes(argv)
          line.parse!(argv)
          return help(out) if line.help?

          new(line.root, line.recording, out: out).call(argv.shift, command)
        end

        def self.after_dashes(argv)
          argv.slice!(argv.index("--") || argv.size..).drop(1)
        end

        def self.help(out)
          out.puts USAGE
          0
        end

        def self.environment(root, recording)
          Environment.new(root, recording)
        end

        def initialize(root, recording, out:, input: $stdin, env: ENV)
          @root = root
          @env = env
          @recording = where_the_recorder_writes(recording)
          @out = out
          @input = input
        end

        def where_the_recorder_writes(recording)
          given = @env["RUNTIME_ANALYSIS_OUTPUT"]
          given ? File.expand_path(given, @root) : recording
        end

        def call(name = nil, command = [])
          return record(Shellwords.join(command), LABEL) if name.nil? && command.any?

          name ||= TESTS
          record(command.empty? ? known(name) : save(name, Shellwords.join(command)), name)
        end

        private

        def environment
          @environment ||= Environment.new(@root, @recording, env: @env)
        end

        def commands
          @commands ||= Commands.new(Commands.file(@env), @root)
        end

        def known(name)
          commands[name] || save(name, Question.new(Setup.project(@root), @out, @input).call(name))
        end

        def save(name, line)
          commands[name] = line
          @out.puts format(SAVED, name: name, file: commands.file)
          line
        end

        def record(line, label)
          @out.puts format(RECORDING, line: line, recording: shown)
          ignore
          before = runs
          Run.call(environment.to_h(label), line, chdir: @root).tap { @out.puts outcome(before) }
        end

        def ignore
          file = Ignore.new(@root, @recording).call
          @out.puts format(IGNORED, recording: shown, file: file) if file
        end

        def outcome(before)
          return RECORDED unless runs.eql?(before)

          environment.set_up? ? format(CONFIGURED, recording: shown) : NOTHING
        end

        def runs
          Dir[File.join(@recording, "run.*.json")]
        end

        def shown
          @recording.delete_prefix("#{@root}/")
        end
      end
    end
  end
end
