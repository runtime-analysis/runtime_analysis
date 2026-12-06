# frozen_string_literal: true

require "runtime_analysis/query"
require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Mcp
        ROWS = "How many rows to show (default #{Report.top}, or all)".freeze

        def self.serve(recording:, root:)
          server = build(recording: recording, root: root)
          MCP::Server::Transports::StdioTransport.new(server).open
        end

        Recorded = Struct.new(:graphs, :recording, :project)

        class Recorded
          def graph = graphs.load(recording)
          def must_be_readable = graph
        end

        def self.build(recording:, root:)
          load_sdk
          recorded = Recorded.new(Index.cache, recording, Project.new(root))
          recorded.must_be_readable
          MCP::Server.new(name: "runtime_analysis", version: VERSION, tools: tools(recorded))
        end

        def self.tools(recorded)
          Tools.all.map { |tool| new(tool, recorded).define }
        end

        def self.load_sdk
          require "mcp"
        rescue LoadError
          raise LoadError, "the MCP server needs the mcp gem: gem install mcp"
        end

        def initialize(tool, recorded)
          @tool = tool
          @recorded = recorded
        end

        def define
          answer = public_method(:answer)
          MCP::Tool.define(name: @tool.tool_name, description: @tool.description, input_schema: schema) do |**args|
            answer.call(args.except(:server_context))
          end
        end

        def answer(args)
          asked = declared.key?(:top) ? args : args.except(:top)
          instance = @tool.new(@recorded.graph, project: @recorded.project)
          Mcp.run(instance, asked, args.fetch(:top, Report.top))
        end

        def schema
          { properties: declared.merge(top: top),
            required: @tool.arguments.select(&:required).map(&:name) }
        end

        def top
          { type: %w[integer string], description: declared.dig(:top, :description) || ROWS }
        end

        def declared
          @tool.arguments.to_h { |arg| [arg.name, property(arg)] }
        end

        def property(argument)
          { type: argument.type, description: argument.description }
        end

        def self.run(instance, args, top)
          response(instance.call(**args).top(top))
        rescue ArgumentError => e
          MCP::Tool::Response.new([{ type: "text", text: e.message }], error: true)
        end

        def self.response(document)
          text = Report.text(document)
          MCP::Tool::Response.new([{ type: "text", text: text }], structured_content: Report.to_h(document))
        end
      end
    end
  end
end
