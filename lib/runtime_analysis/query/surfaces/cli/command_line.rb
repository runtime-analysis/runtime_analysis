# frozen_string_literal: true

require "optparse"
require_relative "usage"
require "runtime_analysis/query/report"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Cli
        class CommandLine
          DEFAULT_RECORDING = "tmp/runtime_analysis"
          RECORDING = "Directory holding the recording (default #{DEFAULT_RECORDING})".freeze

          attr_reader :arguments

          def initialize(tool = nil)
            @tool = tool
            @recording = DEFAULT_RECORDING
            @arguments = {}
          end

          def recording = File.expand_path(@recording)
          def root = @root ? File.expand_path(@root) : Dir.pwd

          def json? = @json == true
          def help? = @help == true

          def top = @arguments.fetch(:top) { @top || Report.top }

          def parse!(argv)
            parser.parse!(argv)
            @arguments[@tool.positional.name] = argv.shift if @tool&.positional && argv.any?
            self
          end

          def help
            parser.help
          end

          def require_all!
            missing = @tool.arguments.select { |argument| argument.required && !@arguments.key?(argument.name) }
            raise ArgumentError, "missing #{missing.map(&:name).join(", ")} for #{@tool.tool_name}" if missing.any?
          end

          private

          def parser
            @parser ||= OptionParser.new(Usage.for(@tool)) do |opts|
              @tool&.arguments&.each { |argument| declare(opts, argument) }
              common(opts)
            end
          end

          def declare(opts, argument)
            flag = "--#{argument.name.to_s.tr("_", "-")}"
            opts.on(argument.type == :boolean ? flag : "#{flag} VALUE", argument.description) do |value|
              @arguments[argument.name] = value
            end
          end

          def common(opts)
            opts.on("--recording DIR", RECORDING) { @recording = _1 }
            opts.on("--root DIR", "Project root (default the current directory)") { @root = _1 }
            rows(opts) unless @tool&.arguments&.any? { |argument| argument.name == :top }
            opts.on("--json", "Print JSON") { @json = true }
            opts.on("--help", "Describe the tool and its options") { @help = true }
          end

          def rows(opts)
            opts.on("--top N", "How many rows to show (default #{Report.top}, or all)") { @top = _1 }
          end
        end
      end
    end
  end
end
