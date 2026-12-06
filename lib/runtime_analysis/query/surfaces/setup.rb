# frozen_string_literal: true

require "fileutils"
require "runtime_analysis/query/report"
require_relative "setup/project"
require_relative "setup/changes"
require_relative "setup/agents"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Setup
        STEPS = File.expand_path("setup/steps.md", __dir__)
        MARKS = { done: %i[bold green], already: %i[dim], you: %i[yellow], optional: %i[cyan] }.freeze
        RECORD = { rspec: "bundle exec rspec", minitest: "bundle exec rake test" }.freeze
        NEXT = [["RUNTIME_ANALYSIS_ENABLED=1 %<record>s", "record your tests"],
                ["ra verify_mock %<tests>s", "the stubs your real code never agreed with"],
                ["ra tools", "everything else you can ask"]].freeze
        MORE = "ra setup --print has every step, with your editor, CI and production."
        YOURS = "Some of it is left to you, above."
        HAND_OVER = " Or hand it to your coding agent: ra setup --agent"

        def self.command(argv, out)
          new(out).call(argv)
        end

        def self.steps
          File.read(STEPS)
        end

        def self.project(root)
          Project.new(root)
        end

        def self.record_command(framework)
          RECORD[framework]
        end

        def initialize(out, root: Dir.pwd, path: ENV.fetch("PATH", ""), start: Kernel.public_method(:exec),
                       run: Kernel.public_method(:system))
          @out = out
          @project = Project.new(root)
          @agents = Agents.new(out, path, start)
          @run = run
        end

        def call(argv)
          return 0.tap { @out.puts Setup.steps } if argv.include?("--print")
          return 0.tap { @agents.hand_over(name_after("--agent", argv)) } if argv.include?("--agent")

          automate
          0
        end

        private

        def name_after(flag, argv)
          name = argv.at(argv.index(flag) + 1)
          name unless name.to_s.start_with?("--")
        end

        def automate
          @out.puts "Setting up runtime_analysis in #{@project.root} (#{@project})\n\n"
          rows = Changes.new(@project, @run).rows
          rows.each { |row| @out.puts line(row) }
          @out.puts following(rows)
        end

        def line(row)
          "  #{paint.call(row.status.to_s.ljust(8), *MARKS.fetch(row.status))} #{row.file.ljust(42)} #{row.note}"
        end

        def following(rows)
          "\nNext:\n#{commands.join("\n")}\n\n#{MORE}#{left(rows)}"
        end

        def left(rows)
          "\n#{YOURS}#{HAND_OVER if @agents.any?}" if rows.map(&:status).include?(:you)
        end

        def commands
          width = filled.first.first.size
          filled.map { |command, note| "  #{command.ljust(width)}   #{note}" }
        end

        def filled
          framework = @project.framework || :rspec
          words = { record: RECORD.fetch(framework), tests: framework == :minitest ? "test" : "spec" }
          NEXT.map { |command, note| [format(command, words), note] }
        end

        def paint
          @paint ||= Report.paint(@out)
        end
      end
    end
  end
end
