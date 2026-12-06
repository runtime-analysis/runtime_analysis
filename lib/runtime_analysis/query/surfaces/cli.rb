# frozen_string_literal: true

require "runtime_analysis/query"
require "runtime_analysis/query/surfaces"
require "runtime_analysis/query/index"
require "runtime_analysis/recording"
require_relative "cli/answer"
require_relative "cli/command_line"
require_relative "rerun"
require_relative "crystallise"
require_relative "record"
require "runtime_analysis/errors"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Cli
        def self.run(argv, out: $stdout, err: $stderr, graphs: Index)
          new(argv, out, err, graphs).run
        end

        def self.command_line(tool = nil) = CommandLine.new(tool)

        def initialize(argv, out, err, graphs)
          @argv = argv
          @out = out
          @err = err
          @graphs = graphs
        end

        REQUIRED = "a tool or command is required: record, rerun, crystallise, or a tool's name"
        COMMANDS = { "rerun" => :rerun, "record" => :record,
                     "crystallise" => :crystallise, "crystallize" => :crystallise }.freeze

        def run
          dispatch(tool_name)
        rescue ArgumentError, Errors.unusable_options, Recording.newer_format => e
          complain(e)
        rescue Errors.reader_gone
          0
        end

        private

        def paint
          @paint ||= Report.paint(@out)
        end

        def command_line(tool = nil)
          Cli.command_line(tool)
        end

        def rerun = Rerun.command(@argv, command_line, @graphs, @out)

        def record = Record.command(@argv, command_line, @out)

        def crystallise = Crystallise.command(@argv, command_line, @graphs, @out)

        def complain(error)
          @err.puts "ra: #{error}"
          2
        end

        def dispatch(name)
          raise ArgumentError, REQUIRED if name.nil?
          return __send__(COMMANDS.fetch(name)) if COMMANDS.key?(name)

          execute(Tools.find(name))
        end

        def tool_name
          @argv.delete_at(first_word(0))
        end

        def first_word(index)
          word = @argv.at(index)
          return index unless word&.start_with?("--")

          first_word(index + (word == "--json" ? 1 : 2))
        end

        def execute(tool)
          line = command_line(tool).parse!(@argv)
          return describe(tool) if line.help?

          answer(tool, line)
        end

        def describe(tool)
          @out.puts command_line(tool).help
          0
        end

        def answer(tool, line)
          line.require_all!
          Answer.new(@out, paint).call(tool, @graphs.load(line.recording), line)
        end
      end
    end
  end
end
