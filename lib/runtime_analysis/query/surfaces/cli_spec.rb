# frozen_string_literal: true

require "stringio"
require "runtime_analysis/query/surfaces/cli"

module RuntimeAnalysis
  module Query
    module Surfaces
      RSpec.describe Cli do
        let(:out) { StringIO.new }
        let(:err) { StringIO.new }
        let(:root) { File.dirname(RecordedFixture.dir) }
        let(:stubbed) { StubbedProject.root }

        def run(*argv)
          described_class.run(argv + ["--recording", RecordedFixture.dir, "--root", root], out: out, err: err)
        end

        def verify(*argv)
          described_class.run(["verify_mock", "spec", *argv, "--recording", RecordedFixture.dir, "--root", stubbed],
                              out: out, err: err)
        end

        it "hands out the command line a command reads its options from, for a tool or for none" do
          expect(described_class.command_line.parse!(%w[--root app]).root).to eq File.expand_path("app")
          expect(described_class.command_line(Tools.find("what_calls")).help).to start_with("Usage: ra what_calls")
        end

        it "asks for a tool or a command when given none, since the binary lists the tools" do
          expect(run).to eq 2
          expect(err.string).to include("a tool or command is required")
        end

        it "runs a tool with its positional argument, prints text and exits 1 for an error it found" do
          expect(verify).to eq 1
          expect(out.string).to start_with("verify_mock spec\n· 5 stubs · 1 false positive · 1 unverified\n")
          expect(out.string).to include("spec/models/enrollment_spec.rb:4")
        end

        it "exits 0 for a tool that found no error" do
          expect(run("what_calls", "Fx::Book#title")).to eq 0
          expect(out.string).to start_with("Fx::Book#title\n· 2 callers in 1 recorded run\n")
        end

        it "finds the tool's name after the options that come before it" do
          asked = ["--json", "--recording", RecordedFixture.dir, "verify_mock", "spec", "--root", stubbed]

          expect(described_class.run(asked, out: out, err: err)).to eq 1
          expect(JSON.parse(out.string)["blocks"].first["type"]).to eq "finding"
        end

        it "prints JSON with --json" do
          verify("--json")
          expect(JSON.parse(out.string)["blocks"].first["type"]).to eq "finding"
        end

        it "shows the first rows with --top and says how many there are" do
          verify("--top", "1")

          expect(out.string).not_to include("legacy_totals")
          expect(out.string).to match(/^· 1 of 2 rows shown\. Set top to a number or to all for more\.$/)
        end

        it "shows every row with --top all" do
          verify("--top", "all")

          expect(out.string).to include("legacy_totals")
          expect(out.string).not_to include("rows shown")
        end

        it "cuts the JSON the same way" do
          verify("--json", "--top", "1")

          blocks = JSON.parse(out.string)["blocks"]
          expect(blocks.size).to eq 2
          expect(blocks.last["lines"].first).to include("rows shown")
        end

        describe "on a terminal" do
          let(:out) { Class.new(StringIO) { def tty? = true }.new }

          it "colours a tool's answer" do
            verify

            expect(out.string).to start_with("\e[1mverify_mock spec\e[0m\n")
          end

          it "leaves JSON as it is" do
            verify("--json")

            expect(out.string).not_to include("\e[")
          end
        end

        it "says so, with exit 2, when the recording is in a format newer than it reads" do
          Dir.mktmpdir do |dir|
            File.write(File.join(dir, "query_parameters.json.1.1.0"), "[9,1000000]\n")

            asked = %W[what_calls Thing#call --recording #{dir} --root #{dir}]

            expect(described_class.run(asked, out: out, err: err)).to eq 2
            expect(err.string).to include("this recording is in format 1000000")
          end
        end

        it "prints to the terminal's own output and errors unless told where" do
          expect { described_class.run(%w[what_calls --help]) }.to output(/\AUsage: ra what_calls/).to_stdout
          expect { described_class.run([]) }.to output(/a tool or command is required/).to_stderr
        end

        it "reports a tool's argument that was not given on stderr with exit 2" do
          expect(run("what_calls")).to eq 2
          expect(err.string).to eq "ra: missing method for what_calls\n"
        end

        it "says so when it is asked to rerun a file no recorded example reaches" do
          expect(run("rerun", "app/nothing.rb")).to eq 1
          expect(out.string).to eq "ra: no recorded example reaches app/nothing.rb\n"
        end

        it "reports an unknown tool on stderr with exit 2" do
          expect(run("nope")).to eq 2
          expect(err.string).to include("unknown tool")
        end

        describe "help" do
          let(:usage) do
            <<~TEXT
              Usage: ra what_calls <method> [options]

              Every caller of a method from real runs, with where and how often.

              Arguments:
                  <method>  Method as Klass#name or Klass.name

              Options:
            TEXT
          end

          it "describes a tool, its argument and its options with --help, without running it" do
            expect(run("what_calls", "--help")).to eq 0
            expect(out.string).to start_with(usage)
            expect(out.string).to include("--recording DIR", "--json", "--help", "--top N")
            expect(out.string).not_to include("recorded run")
          end

          it "lists a tool's own options with their descriptions" do
            run("what_it_receives", "--help")
            expect(out.string).to match(/--by-caller\s+Break the classes down per calling method/)
          end
        end

        it "ends quietly when the reader of its output goes away" do
          closed = Class.new(StringIO) { def puts(*) = raise(Errors.reader_gone) }.new

          expect(described_class.run(["what_calls", "--help"], out: closed, err: err)).to eq 0
          expect(err.string).to eq ""
        end

        describe "rerun" do
          let(:rerun) { instance_double(Rerun, call: 0) }

          before { allow(Rerun).to receive(:new).and_return(rerun) }

          def rerun_with(*argv)
            command = ["rerun", "--recording", RecordedFixture.dir, "--root", root, *argv]
            described_class.run(command, out: out, err: err)
          end

          it "records the examples that reach a file again, and exits as the run did" do
            expect(rerun_with("app/fx.rb")).to eq 0
            expect(rerun).to have_received(:call).with("app/fx.rb", [])
          end

          it "hands everything after -- to the run as the command" do
            rerun_with("app/fx.rb", "--", "bin/rails", "test")

            expect(rerun).to have_received(:call).with("app/fx.rb", %w[bin/rails test])
          end

          it "reports a missing file on stderr with exit 2" do
            expect(rerun_with).to eq 2
            expect(err.string).to include("rerun needs a file")
          end
        end

        describe "crystallise" do
          def crystallise(*argv)
            described_class.run([*argv, "--recording", RecordedFixture.dir, "--root", root], out: out, err: err)
          end

          it "prints the signatures a recording saw for a file, in the notation asked for" do
            expect(crystallise("crystallise", "app/fx.rb", "--rbs")).to eq 0
            expect(out.string).to include("def advance: (Enrollment enrollment, Book book) -> ")
          end

          it "answers to the other spelling" do
            expect(crystallise("crystallize", "app/fx.rb", "--sorbet")).to eq 0
            expect(out.string).to include("sig { params(enrollment: Enrollment, book: Book).returns(")
          end

          it "reports a missing notation on stderr with exit 2" do
            expect(crystallise("crystallise", "app/fx.rb")).to eq 2
            expect(err.string).to include("crystallise needs --sorbet or --rbs")
          end
        end

        describe "record" do
          let(:record) { instance_double(Record, call: 3) }

          before { allow(Record).to receive(:new).and_return(record) }

          it "runs a named command with recording on, and exits as the command did" do
            status = described_class.run(["record", "dev", "--root", root, "--", "bin/dev"], out: out, err: err)

            expect(status).to eq 3
            expect(Record).to have_received(:new).with(root, File.join(Dir.pwd, "tmp/runtime_analysis"), out: out)
            expect(record).to have_received(:call).with("dev", %w[bin/dev])
          end

          it "reports a name with no command to run on stderr with exit 2" do
            allow(record).to receive(:call).and_raise(ArgumentError, "record needs a command")

            expect(described_class.run(%w[record jobs], out: out, err: err)).to eq 2
            expect(err.string).to eq "ra: record needs a command\n"
          end
        end
      end
    end
  end
end
