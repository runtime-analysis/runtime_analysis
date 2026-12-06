# frozen_string_literal: true

require "stringio"
require "tmpdir"
require "runtime_analysis/query/surfaces/cli"
require "runtime_analysis/query/surfaces/record"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Record
        RSpec.describe Record do
          around do |example|
            Dir.mktmpdir do |dir|
              @root = File.join(File.realpath(dir), "shop")
              @config = File.join(dir, "config")
              FileUtils.mkdir_p(File.join(@root, "spec"))
              File.write(File.join(@root, "spec/spec_helper.rb"), "")
              example.run
            end
          end

          attr_reader :root, :config

          let(:recording) { File.join(root, "tmp/runtime_analysis") }
          let(:ran) { [] }
          let(:exit_status) { 0 }
          let(:records) { true }
          let(:run) do
            lambda do |env, line, **options|
              ran << [env, line, options]
              FileUtils.mkdir_p(recording)
              File.write(File.join(recording, "run.#{ran.size}.json"), "{}") if records
              exit_status
            end
          end
          let(:out) { StringIO.new }
          let(:typed) { "" }
          let(:terminal) { true }
          let(:input) { StringIO.new(typed).tap { |io| allow(io).to receive(:tty?).and_return(terminal) } }
          let(:shell) { { "XDG_CONFIG_HOME" => config } }
          let(:saved) { JSON.parse(File.read(File.join(config, "runtime_analysis/commands.json"))) }

          subject(:record) { described_class.new(root, recording, out: out, input: input, env: shell) }

          before { allow(Run).to receive(:call, &run) }

          it "builds the environment that turns recording on for a command run from a root" do
            expect(described_class.environment(root, recording).to_h)
              .to include("RUNTIME_ANALYSIS_OUTPUT" => recording, "RUNTIME_ANALYSIS_ROOT" => root)
          end

          def line
            ran.first[1]
          end

          context "when RUNTIME_ANALYSIS_OUTPUT points the recording elsewhere" do
            let(:shell) { { "XDG_CONFIG_HOME" => config, "RUNTIME_ANALYSIS_OUTPUT" => "out-dir" } }
            let(:run) do
              lambda do |_env, _line, **_options|
                ran << :ran
                FileUtils.mkdir_p(File.join(root, "out-dir"))
                File.write(File.join(root, "out-dir", "run.1.json"), "{}")
                exit_status
              end
            end

            it "looks for the recording where the override put it, not the default directory" do
              record.call(nil, %w[bin/rails test])

              expect(out.string).to include("ra: recording `bin/rails test` into out-dir", "ra: recorded.")
              expect(out.string).not_to include("nothing was recorded")
            end
          end

          describe "a command given after --" do
            it "runs it from the project's root with recording switched on, and exits as it did" do
              status = record.call(nil, %w[bin/rails test])

              env, _, how = ran.first
              expect(line).to eq "bin/rails test"
              expect(env).to include("RUBYOPT" => "-rruntime_analysis/inject", "RUNTIME_ANALYSIS_ROOT" => root,
                                     "RUNTIME_ANALYSIS_OUTPUT" => recording, "RUNTIME_ANALYSIS_LABEL" => "record")
              expect(how).to eq(chdir: root)
              expect(status).to eq 0
            end

            it "keeps an argument with a space in it whole" do
              record.call(nil, ["bin/rails", "runner", "puts 1"])

              expect(line).to eq 'bin/rails runner puts\ 1'
            end

            it "saves nothing" do
              record.call(nil, %w[bin/rails test])

              expect(Dir.exist?(config)).to be false
            end

            it "says what it records, where to, and what to do next" do
              record.call(nil, %w[bin/rails test])

              expect(out.string).to eq "ra: recording `bin/rails test` into tmp/runtime_analysis\n" \
                                       "ra: recorded. `ra tools` lists what you can ask about it.\n"
            end

            context "when the command fails" do
              let(:exit_status) { 3 }

              it "exits as the command did" do
                expect(record.call(nil, %w[bin/rails test])).to eq 3
              end
            end

            context "when a project set up with the gem records nothing new" do
              let(:records) { false }

              before { File.write(File.join(root, "Gemfile"), %(gem "runtime_analysis"\n)) }

              it "leaves the reason to the project's configuration" do
                record.call(nil, %w[true])

                expect(out.string).to end_with("ra: nothing new in tmp/runtime_analysis. This project's own " \
                                               "configuration decides what it records.\n")
              end
            end

            context "when the command loads none of the project's code" do
              let(:records) { false }

              it "says nothing was recorded, and why that happens" do
                record.call(nil, %w[true])

                expect(out.string).to end_with(
                  "ra: nothing was recorded. No Ruby program the command started loaded code from app or lib.\n"
                )
              end
            end
          end

          describe "a command given after a name and --" do
            it "is saved under that name, and labels the run" do
              record.call("dev", %w[bin/rails server])

              expect(saved).to eq(root => { "dev" => "bin/rails server" })
              expect(ran.first[0]).to include("RUNTIME_ANALYSIS_LABEL" => "dev")
              expect(out.string)
                .to include("ra: saved for `ra record dev`, in #{config}/runtime_analysis/commands.json\n")
            end

            it "runs the next time the name is given alone" do
              record.call("dev", %w[bin/rails server])
              record.call("dev")

              expect(ran.map { |_, line, _| line }).to eq ["bin/rails server", "bin/rails server"]
            end
          end

          describe "with no command saved" do
            it "asks once, offering the command the project's files suggest" do
              record.call

              expect(out.string).to start_with("ra: which command should `ra record test` run? [bundle exec rspec] ")
              expect(line).to eq "bundle exec rspec"
              expect(saved).to eq(root => { "test" => "bundle exec rspec" })
            end

            it "says how to change the answer" do
              record.call

              expect(out.string).to include("Change it with: ra record test -- <command>\n")
            end

            it "does not ask again" do
              record.call
              out.truncate(0)
              record.call

              expect(out.string).not_to include("which command")
            end

            context "when another command is typed" do
              let(:typed) { "  bin/rspec --tag fast\n" }

              it "runs and saves that" do
                record.call

                expect(line).to eq "bin/rspec --tag fast"
                expect(saved).to eq(root => { "test" => "bin/rspec --tag fast" })
              end
            end

            context "for the server of a Rails app" do
              before do
                FileUtils.mkdir_p(File.join(root, "config"))
                File.write(File.join(root, "config/application.rb"), "")
              end

              it "offers bin/rails server" do
                record.call("dev")

                expect(line).to eq "bin/rails server"
                expect(ran.first[0]).to include("RUNTIME_ANALYSIS_LABEL" => "dev")
              end

              it "offers bin/dev when the app has one" do
                FileUtils.mkdir_p(File.join(root, "bin"))
                File.write(File.join(root, "bin/dev"), "")
                record.call("dev")

                expect(line).to eq "bin/dev"
              end

              it "offers bundle exec rspec for its tests, when it tests with RSpec" do
                record.call

                expect(line).to eq "bundle exec rspec"
              end
            end

            context "for the server of a project that is not a Rails app and has no bin/dev" do
              it "has nothing to offer" do
                expect { record.call("dev") }.to raise_error(ArgumentError, /ra record dev -- <command>/)
                expect(out.string).to eq "ra: which command should `ra record dev` run? "
              end
            end

            context "for the tests of a project that tests with Minitest outside Rails" do
              before do
                FileUtils.mkdir_p(File.join(root, "test"))
                FileUtils.rm(File.join(root, "spec/spec_helper.rb"))
                File.write(File.join(root, "test/test_helper.rb"), "")
              end

              it "offers bundle exec rake test" do
                record.call

                expect(line).to eq "bundle exec rake test"
              end
            end

            context "for the tests of a project with neither a spec helper nor a test helper" do
              before { FileUtils.rm(File.join(root, "spec/spec_helper.rb")) }

              it "has nothing to offer" do
                expect { record.call }.to raise_error(ArgumentError, /ra record test -- <command>/)
              end
            end

            context "for the tests of a Rails app that tests with Minitest" do
              before do
                FileUtils.mkdir_p([File.join(root, "config"), File.join(root, "test")])
                File.write(File.join(root, "config/application.rb"), "")
                FileUtils.rm(File.join(root, "spec/spec_helper.rb"))
                File.write(File.join(root, "test/test_helper.rb"), "")
              end

              it "offers bin/rails test, which is how Rails runs them" do
                record.call

                expect(line).to eq "bin/rails test"
              end
            end

            context "for a name it has nothing to offer for" do
              let(:typed) { "bin/jobs\n" }

              it "asks without an offer" do
                record.call("jobs")

                expect(out.string).to start_with("ra: which command should `ra record jobs` run? ra: saved for")
                expect(line).to eq "bin/jobs"
              end

              context "when nothing is typed" do
                let(:typed) { "" }

                it "runs nothing and says how to give one" do
                  expect { record.call("jobs") }.to raise_error(ArgumentError, "record needs a command: " \
                                                                               "ra record jobs -- <command>")
                  expect(ran).to be_empty
                end
              end
            end

            context "with no terminal to ask at" do
              let(:terminal) { false }

              it "takes what it would have offered, and says so" do
                record.call

                expect(out.string).to start_with("ra: `ra record test` runs bundle exec rspec\n")
                expect(line).to eq "bundle exec rspec"
              end

              it "runs nothing when it has nothing to offer, and offers nothing" do
                expect { record.call("jobs") }.to raise_error(ArgumentError, /ra record jobs -- <command>/)
                expect(out.string).to be_empty
              end
            end
          end

          context "in a git repository that would show the recording" do
            before { system("git", "-C", root, "init", out: Platform.discard, err: Platform.discard) }

            it "has git ignore it on this machine, and says so" do
              record.call(nil, %w[bin/rails test])

              expect(`git -C #{root} status --porcelain tmp`).to be_empty
              expect(out.string).to include("ra: git ignores tmp/runtime_analysis here from now on, through " \
                                            ".git/info/exclude, which is never committed\n")
            end
          end

          describe ".command" do
            let(:command_line) { Cli.command_line }

            before do
              @shell_config = ENV.fetch("XDG_CONFIG_HOME", nil)
              ENV["XDG_CONFIG_HOME"] = config
              $stdin = input
            end

            after do
              $stdin = STDIN
              ENV["XDG_CONFIG_HOME"] = @shell_config
            end

            def command(*argv)
              Dir.chdir(root) { described_class.command(argv, command_line, out) }
            end

            it "takes the name before -- and the command after it" do
              command("dev", "--", "bin/rails", "server", "-p", "4000")

              expect(line).to eq "bin/rails server -p 4000"
              expect(saved).to eq(root => { "dev" => "bin/rails server -p 4000" })
            end

            it "takes the first word as the name" do
              command("dev", "server", "--", "bin/dev")

              expect(saved).to eq(root => { "dev" => "bin/dev" })
            end

            it "takes neither, and asks at the terminal for the command that runs the tests" do
              expect(command).to eq 0

              expect(out.string).to include("ra record test")
              expect(line).to eq "bundle exec rspec"
            end

            it "prints usage for --help and records nothing" do
              expect(command("--help")).to eq 0
              expect(out.string).to include("Usage: ra record", "ra record -- <command>")
              expect(ran).to be_empty
            end

            it "leaves a --help meant for the command after -- alone" do
              command("--", "bundle", "exec", "rspec", "--help")

              expect(line).to eq "bundle exec rspec --help"
            end
          end
        end
      end
    end
  end
end
