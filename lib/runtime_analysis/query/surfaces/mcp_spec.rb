# frozen_string_literal: true

require "json"
require "stringio"
require "tmpdir"
require "fileutils"
require "runtime_analysis/query/surfaces/mcp"

module RuntimeAnalysis
  module Query
    module Surfaces
      RSpec.describe Mcp do
        subject(:server) do
          described_class.build(recording: RecordedFixture.dir, root: StubbedProject.root)
        end

        def rpc(id, method, params = nil)
          request = { jsonrpc: "2.0", id: id, method: method, params: params }.compact
          JSON.parse(server.handle_json(JSON.generate(request)))
        end

        it "says what it is and which version when an agent connects" do
          client = { protocolVersion: "2025-03-26", capabilities: {}, clientInfo: { name: "agent", version: "1" } }

          expect(rpc(0, "initialize", client)["result"]["serverInfo"])
            .to include("name" => "runtime_analysis", "version" => VERSION)
        end

        it "does not start on a recording it cannot read" do
          expect { described_class.build(recording: File.join(Dir.tmpdir, "ra-no-recording"), root: ".") }
            .to raise_error(SystemCallError)
        end

        it "says which gem to install when the mcp gem cannot be loaded" do
          allow(described_class).to receive(:require).with("mcp").and_raise(LoadError, "cannot load such file -- mcp")

          expect { server }.to raise_error(LoadError, "the MCP server needs the mcp gem: gem install mcp")
        end

        it "describes each argument by its type, and names the ones a tool cannot do without" do
          schema = rpc(1, "tools/list")["result"]["tools"].to_h { |tool| [tool["name"], tool["inputSchema"]] }

          expect(schema["what_it_receives"]["properties"]["by_caller"])
            .to eq("type" => "boolean", "description" => "Break the classes down per calling method")
          expect(schema["what_it_receives"]["required"]).to eq ["method"]
          expect(schema["verify_mock"]["properties"]["top"])
            .to eq("type" => %w[integer string], "description" => "How many rows to show (default 30, or all)")
        end

        it "refuses a call that leaves out an argument the tool cannot do without, or gives one of the wrong type" do
          missing = rpc(11, "tools/call", { name: "what_calls", arguments: {} })["result"]
          mistyped = rpc(12, "tools/call", { name: "what_it_receives",
                                             arguments: { method: "Fx::Book#title", by_caller: "yes" } })["result"]

          expect(missing).to include("isError" => true)
          expect(missing["content"].first["text"]).to eq "Missing required arguments: method"
          expect(mistyped["content"].first["text"]).to eq "Invalid arguments: value at `/by_caller` is not a boolean"
        end

        it "gives a tool the arguments it was called with" do
          result = rpc(3, "tools/call", { name: "what_calls", arguments: { method: "Fx::Book#title" } })["result"]

          expect(result["content"]).to match [{ "type" => "text", "text" => start_with("Fx::Book#title\n· 2 callers") }]
        end

        it "lists every proven tool with a schema built from its arguments" do
          tools = rpc(1, "tools/list")["result"]["tools"]
          verify_mock = tools.find { |tool| tool["name"] == "verify_mock" }

          expect(verify_mock["description"]).to include("Stubs")
          expect(verify_mock["inputSchema"]["properties"]).to include("spec" => hash_including("type" => "string"))
          expect(verify_mock["inputSchema"]["required"]).to eq []
        end

        it "runs a tool and returns the text plus the structured document" do
          result = rpc(2, "tools/call", { name: "verify_mock", arguments: { spec: "spec" } })["result"]

          expect(result["content"].first["text"]).to start_with("verify_mock spec\n")
          expect(result["structuredContent"]["blocks"].first["type"]).to eq "finding"
        end

        it "lets every tool be asked for its top rows" do
          tools = rpc(6, "tools/list")["result"]["tools"]

          expect(tools.map { |tool| tool["inputSchema"]["properties"].key?("top") }).to all(be true)
        end

        it "returns the first rows asked for, in the text and in the structured document" do
          result = rpc(7, "tools/call", { name: "verify_mock", arguments: { spec: "spec", top: 1 } })["result"]

          expect(result["content"].first["text"]).to include("1 of 2 rows shown")
          expect(result["structuredContent"]["blocks"].count { |block| block["type"] == "finding" }).to eq 1
        end

        it "reports a bad argument as an MCP error result the agent can read, rather than crashing" do
          result = rpc(8, "tools/call", { name: "verify_mock", arguments: { spec: "spec", top: "some" } })["result"]

          expect(result["isError"]).to be true
          expect(result["content"].first["text"]).not_to be_empty
        end

        it "words the error as the tool did, as text" do
          refusing = Class.new { def call(**) = raise(ArgumentError, "top must be a number or all") }.new

          expect(described_class.run(refusing, {}, 30))
            .to have_attributes(error?: true, content: [{ type: "text", text: "top must be a number or all" }])
        end

        context "with a tool that takes a count of its own called top" do
          before do
            Tools.define do
              tool "longest_chains", "The longest chains of calls."
              argument :top, "How many chains"

              def call(top: "3") = document("longest_chains", "asked for #{top}")
            end
          end

          after { Tools.registry.delete("longest_chains") }

          it "describes the count as the tool does" do
            tools = rpc(9, "tools/list")["result"]["tools"]
            chains = tools.find { |tool| tool["name"] == "longest_chains" }

            expect(chains["inputSchema"]["properties"]["top"]).to include("description" => "How many chains")
          end

          it "gives the tool the count it was asked for" do
            result = rpc(10, "tools/call", { name: "longest_chains", arguments: { top: 2 } })["result"]

            expect(result["content"].first["text"]).to include("asked for 2")
          end
        end

        describe "serving an agent over stdio" do
          around do |example|
            stdin = $stdin
            stdout = $stdout
            example.run
          ensure
            $stdin = stdin
            $stdout = stdout
          end

          def serve(*requests)
            $stdin = StringIO.new(requests.map { |request| "#{JSON.generate(jsonrpc: "2.0", **request)}\n" }.join)
            $stdout = answers = StringIO.new
            described_class.serve(recording: RecordedFixture.dir, root: StubbedProject.root)
            answers.string.lines.map { |line| JSON.parse(line) }
          end

          it "answers each request it reads, until the agent closes the stream" do
            call = { name: "verify_mock", arguments: { spec: "spec" } }
            listed, called = serve({ id: 1, method: "tools/list" }, { id: 2, method: "tools/call", params: call })

            expect(listed["result"]["tools"].map { |tool| tool["name"] }).to include("verify_mock", "what_calls")
            expect(called["result"]["content"].first["text"]).to start_with("verify_mock spec\n")
          end
        end

        context "when the recording changes while the server runs" do
          subject(:server) { described_class.build(recording: recording, root: StubbedProject.root) }

          let(:recording) { File.join(Dir.mktmpdir("ra-mcp"), "recording") }

          before { FileUtils.cp_r(RecordedFixture.dir, recording) }
          after { FileUtils.rm_rf(File.dirname(recording)) }

          it "answers from the recording as it is now" do
            params = { name: "verify_mock", arguments: { spec: "spec" } }
            expect(rpc(4, "tools/call", params)["result"]["content"].first["text"]).to include("1 false positive")

            FileUtils.rm_f(Dir[File.join(recording, "*")])

            expect(rpc(5, "tools/call", params)["result"]["content"].first["text"]).to include("0 false positives")
          end
        end
      end
    end
  end
end
