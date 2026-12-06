# frozen_string_literal: true

require "runtime_analysis/query/tools"
require "runtime_analysis/query/surfaces/cli"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Cli
        RSpec.describe CommandLine do
          subject(:line) { described_class.new(Tools.find("what_it_receives")) }

          it "defaults to the gem's recording directory under the current directory" do
            expect(described_class.new.parse!([]))
              .to have_attributes(recording: File.join(Dir.pwd, "tmp/runtime_analysis"), root: Dir.pwd)
          end

          it "reads the paths it is given from the current directory" do
            line = described_class.new.parse!(%w[--recording tmp/rec --root app])

            expect(line).to have_attributes(recording: File.join(Dir.pwd, "tmp/rec"), root: File.join(Dir.pwd, "app"))
          end

          it "takes the options out of argv, wherever they sit, and then the positional argument" do
            argv = ["--recording", "/rec", "Fx::Book#title", "--by-caller", "--root", "/app", "--json"]
            line.parse!(argv)

            expect(line).to have_attributes(recording: "/rec", root: "/app", json?: true, help?: false)
            expect(line.arguments).to eq(method: "Fx::Book#title", by_caller: true)
            expect(argv).to be_empty
          end

          it "leaves what it does not recognise in argv when there is no tool" do
            argv = %w[what_calls --recording rec]
            described_class.new.parse!(argv)

            expect(argv).to eq %w[what_calls]
          end

          it "shows 30 rows unless --top says otherwise" do
            expect(line.parse!([]).top).to eq 30
            expect(described_class.new(Tools.find("what_it_receives")).parse!(%w[--top all]).top).to eq "all"
          end

          it "shows as many rows as a tool with its own top argument was asked for" do
            chains = Tools.define { argument :top, "How many chains" }
            parsed = described_class.new(chains).parse!(%w[--top 50])

            expect(parsed.arguments).to eq(top: "50")
            expect(parsed.top).to eq "50"
          end

          it "takes the first word left as the positional argument, and leaves the rest" do
            argv = %w[Fx::Book#title Fx::Book#pages]
            line.parse!(argv)

            expect(line.arguments).to eq(method: "Fx::Book#title")
            expect(argv).to eq %w[Fx::Book#pages]
          end

          it "leaves a word alone for a tool that takes no positional argument" do
            argv = %w[extra]
            chains = Tools.define { argument :top, "How many chains" }

            expect(described_class.new(chains).parse!(argv).arguments).to be_empty
            expect(argv).to eq %w[extra]
          end

          it "notes a request for help, and nothing that was not asked for" do
            expect { line.parse!(%w[--help]) }.not_to raise_error
            expect(line).to have_attributes(help?: true, json?: false)
          end

          describe "checking that every required argument was given" do
            it "raises for the one that was not, and names no other" do
              expect { line.parse!([]).require_all! }
                .to raise_error(ArgumentError, "missing method for what_it_receives")
            end

            it "names each of several" do
              between = Tools.define do
                argument :from, "Where it starts", required: true
                argument :to, "Where it ends", required: true
              end

              expect { described_class.new(between).parse!([]).require_all! }
                .to raise_error(ArgumentError, /\Amissing from, to for /)
            end

            it "is content once they are given, whatever optional ones are not" do
              expect { line.parse!(%w[Fx::Book#title]).require_all! }.not_to raise_error
            end
          end

          it "words the tool's help from its declarations" do
            expect(line.help).to start_with("Usage: ra what_it_receives <method> [options]")
            expect(line.help).to match(/--by-caller\s+Break the classes down per calling method/)
          end

          it "words the general help when there is no tool, with the options every command takes" do
            expect(described_class.new.help).to eq <<~TEXT
              Usage: ra <tool> [argument] [options]

              Options:
                      --recording DIR              Directory holding the recording (default tmp/runtime_analysis)
                      --root DIR                   Project root (default the current directory)
                      --top N                      How many rows to show (default 30, or all)
                      --json                       Print JSON
                      --help                       Describe the tool and its options
            TEXT
          end
        end
      end
    end
  end
end
