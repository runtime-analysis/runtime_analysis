# frozen_string_literal: true

require "stringio"
require "tmpdir"
require "fileutils"
require "runtime_analysis/query/surfaces/setup"
require "runtime_analysis/ruby_parsing"

module RuntimeAnalysis
  module Query
    module Surfaces
      RSpec.describe Setup, mutant_expression: ["RuntimeAnalysis::Query::Surfaces::Setup*",
                                                "RuntimeAnalysis::Query::Surfaces::Setup::Project*"] do
        let(:root) { Dir.mktmpdir("ra-setup") }
        let(:bin) { File.join(root, "bin-on-path") }
        let(:path) { bin }
        let(:out) { StringIO.new }
        let(:started) { [] }
        let(:ran) { [] }
        let(:ran_in) { [] }
        let(:bundler) { ->(*command, chdir:) { ran << command if ran_in << chdir } }

        after { FileUtils.rm_rf(root) }

        def file(path, text = "")
          FileUtils.mkdir_p(File.dirname(File.join(root, path)))
          File.write(File.join(root, path), text)
        end

        def read(path)
          File.read(File.join(root, path))
        end

        def installed(*executables)
          executables.each do |name|
            file("bin-on-path/#{name}", "#!/bin/sh\n")
            File.chmod(0o755, File.join(bin, name))
          end
        end

        def reported
          out.string.lines.grep(/\A  (done|already|you|optional) /).map { |line| line.strip.squeeze(" ") }
        end

        it "reads the project at a root for whoever else asks about it" do
          file("spec/spec_helper.rb")

          expect(described_class.project(root)).to have_attributes(root: root, framework: :rspec)
        end

        it "knows the command that records each framework's tests, and none for no framework" do
          expect(described_class.record_command(:rspec)).to eq "bundle exec rspec"
          expect(described_class.record_command(:minitest)).to eq "bundle exec rake test"
          expect(described_class.record_command(nil)).to be_nil
        end

        def setup(*argv)
          described_class.new(out, root: root, path: path, start: ->(*command) { started << command }, run: bundler)
                         .call(argv)
        end

        def rails_with_rspec
          file("Gemfile", %(gem "rails"\ngem "runtime_analysis"\n))
          file("config/application.rb")
          file("spec/spec_helper.rb", "# frozen_string_literal: true\n\nRSpec.configure do |config|\nend\n")
          FileUtils.mkdir_p([File.join(root, "app"), File.join(root, "lib")])
        end

        describe "in a Rails app that tests with RSpec" do
          before { rails_with_rspec }

          it "writes an initializer that records only when asked, over the directories the app keeps its code in" do
            setup

            expect(read("config/initializers/runtime_analysis.rb")).to eq <<~RUBY
              if ENV["RUNTIME_ANALYSIS_ENABLED"]
                RuntimeAnalysis.configure do |c|
                  c.included = %w[app lib]
                  c.recording_dir = ENV.fetch("RUNTIME_ANALYSIS_OUTPUT", "tmp/runtime_analysis")
                  c.tier = ENV.fetch("RUNTIME_ANALYSIS_TIER", "raises")
                end
                RuntimeAnalysis.start!
                at_exit { RuntimeAnalysis.finish! }
              end
            RUBY
          end

          it "names each example in the recording, below the helper's magic comment and above its code" do
            setup

            expect(read("spec/spec_helper.rb"))
              .to start_with(%(# frozen_string_literal: true\n\nrequire "runtime_analysis/rspec"\n\nRSpec.configure do))
          end

          it "counts a bare or an indented comment among those the helper opens with" do
            file("spec/spec_helper.rb",
                 "# frozen_string_literal: true\n#\n  # Loaded by .rspec.\nRSpec.configure { }\n")
            setup

            expect(read("spec/spec_helper.rb")).to eq "# frozen_string_literal: true\n#\n  # Loaded by .rspec.\n" \
                                                      "require \"runtime_analysis/rspec\"\n\nRSpec.configure { }\n"
          end

          it "ends a helper's last comment before adding to it, so the require is not written inside it" do
            file("spec/spec_helper.rb", "# frozen_string_literal: true")
            setup

            expect(read("spec/spec_helper.rb"))
              .to eq %(# frozen_string_literal: true\nrequire "runtime_analysis/rspec"\n\n)
          end

          it "starts an empty helper with the require" do
            file("spec/spec_helper.rb", "")
            setup

            expect(read("spec/spec_helper.rb")).to eq %(require "runtime_analysis/rspec"\n\n)
          end

          it "keeps the recording out of git" do
            setup

            expect(read(".gitignore")).to eq "tmp/runtime_analysis/\n"
          end

          it "adds its line to a .gitignore after the ones there, ending the last if it was not ended" do
            file(".gitignore", "*.log")
            setup

            expect(read(".gitignore")).to eq "*.log\ntmp/runtime_analysis/\n"
          end

          it "reports each file in the order it was dealt with, and what was done to it" do
            setup

            expect(reported).to eq [
              "already Gemfile has runtime_analysis",
              "done config/initializers/runtime_analysis.rb records when RUNTIME_ANALYSIS_ENABLED is set",
              "done spec/spec_helper.rb names each test in the recording",
              "done .gitignore ignores tmp/runtime_analysis/",
              "optional config/routes.rb to watch a running server, mount RuntimeAnalysis::Web behind your auth: " \
              "ra setup --print"
            ]
          end

          it "reports what was already there the second time" do
            setup
            out.truncate(0)
            setup

            expect(reported.first(4)).to eq [
              "already Gemfile has runtime_analysis",
              "already config/initializers/runtime_analysis.rb configures recording",
              "already spec/spec_helper.rb names each test",
              "already .gitignore ignores the recording"
            ]
          end

          it "says what it did to each file, and what to run next" do
            expect(setup).to eq 0

            expect(out.string).to include("Rails, RSpec, code in app and lib")
            expect(out.string).to match(%r{done +config/initializers/runtime_analysis\.rb})
            expect(out.string).to match(/already +Gemfile/)
            expect(out.string).to include("RUNTIME_ANALYSIS_ENABLED=1 bundle exec rspec")
            expect(out.string).to match(/^\s*ra verify_mock spec\b/).and match(/^\s*ra tools\b/)
          end

          it "names ra as the binary on the PATH, never as something the bundle runs" do
            setup
            setup("--print")

            expect(out.string).not_to include("bundle exec ra")
          end

          it "changes nothing the second time, and says so" do
            setup
            written = %w[config/initializers/runtime_analysis.rb spec/spec_helper.rb .gitignore]
            before = written.map { |path| read(path) }
            out.truncate(0)

            setup

            expect(%w[config/initializers/runtime_analysis.rb spec/spec_helper.rb .gitignore].map { |path| read(path) })
              .to eq before
            expect(out.string).not_to match(/^ +done /)
          end

          it "recommends mounting the stats endpoint behind the app's own guard, and does not mount it" do
            file("config/routes.rb", "Rails.application.routes.draw do\nend\n")

            setup

            expect(out.string).to match(%r{optional +config/routes\.rb +to watch a running server, mount RuntimeAnalysis::Web})
            expect(out.string).not_to include("left to you")
            expect(read("config/routes.rb")).to eq "Rails.application.routes.draw do\nend\n"
          end

          it "sees an endpoint that is already mounted" do
            file("config/routes.rb",
                 %(Rails.application.routes.draw do\n  mount RuntimeAnalysis::Web, at: "/_ra"\nend\n))

            setup

            expect(out.string).to match(%r{already +config/routes\.rb +mounts the stats endpoint})
          end

          it "leaves .gitignore alone when it already ignores tmp" do
            file(".gitignore", "/tmp/*\n")

            setup

            expect(read(".gitignore")).to eq "/tmp/*\n"
          end
        end

        describe "outside Rails" do
          before do
            file("Gemfile", %(gem "runtime_analysis"\n))
            FileUtils.mkdir_p(File.join(root, "lib"))
          end

          it "configures recording at the top of the spec helper, where it runs before the project's code loads" do
            file("spec/spec_helper.rb", %(require "my_gem"\n))

            setup

            enabled = 'if ENV\["RUNTIME_ANALYSIS_ENABLED"\]'
            expect(read("spec/spec_helper.rb")).to match(
              /\Arequire "runtime_analysis"\n#{enabled}\n.*c\.included = %w\[lib\]\n.*^end\n\n/m
            )
            expect(read("spec/spec_helper.rb")).to end_with(%(require "runtime_analysis/rspec"\n\nrequire "my_gem"\n))
          end

          it "says nothing of routes, which only a Rails app has" do
            file("spec/spec_helper.rb")

            setup

            expect(out.string).not_to include("routes.rb")
          end

          it "names each test for Minitest in the test helper" do
            file("test/test_helper.rb", %(require "minitest/autorun"\n))

            setup

            expect(read("test/test_helper.rb")).to include(%(require "runtime_analysis/minitest"\n))
            expect(out.string).to match(/^\s*ra verify_mock test\b/)
          end

          it "says nothing of code directories in a project that has neither app nor lib" do
            FileUtils.rm_rf(File.join(root, "lib"))
            file("spec/spec_helper.rb")

            setup

            expect(out.string).to start_with("Setting up runtime_analysis in #{root} (RSpec)\n")
          end

          it "leaves to you what it cannot place, and points at the steps and at your agent" do
            installed("claude")

            setup

            expect(out.string).to match(/you +no spec_helper\.rb or test_helper\.rb/)
            expect(out.string).to include("ra setup --print", "ra setup --agent")
          end

          it "lays the whole report out in columns, with what to run next" do
            setup

            expect(out.string).to eq <<~TEXT
              Setting up runtime_analysis in #{root} (code in lib)

                already  Gemfile                                    has runtime_analysis
                you      no spec_helper.rb or test_helper.rb        configure recording before your code loads: ra setup --print
                you      no spec_helper.rb or test_helper.rb        name each test in the recording: ra setup --print
                done     .gitignore                                 ignores tmp/runtime_analysis/

              Next:
                RUNTIME_ANALYSIS_ENABLED=1 bundle exec rspec   record your tests
                ra verify_mock spec                            the stubs your real code never agreed with
                ra tools                                       everything else you can ask

              ra setup --print has every step, with your editor, CI and production.
              Some of it is left to you, above.
            TEXT
          end

          it "says of each thing left to you what it is" do
            setup

            expect(reported).to eq [
              "already Gemfile has runtime_analysis",
              "you no spec_helper.rb or test_helper.rb configure recording before your code loads: ra setup --print",
              "you no spec_helper.rb or test_helper.rb name each test in the recording: ra setup --print",
              "done .gitignore ignores tmp/runtime_analysis/"
            ]
          end

          it "does not point at an agent when none is installed" do
            setup

            expect(out.string).to include("ra setup --print")
            expect(out.string).not_to include("ra setup --agent")
          end
        end

        describe "the Gemfile" do
          before { rails_with_rspec }

          it "has the gem added by Bundler when it is missing" do
            file("Gemfile", %(gem "rails"\n))

            setup

            expect(ran).to eq [["bundle", "add", "runtime_analysis", "--group", "development, test"]]
            expect(ran_in).to eq [root]
            expect(reported.first).to eq "done Gemfile added runtime_analysis"
          end

          it "is left to you in a project that has none" do
            FileUtils.rm(File.join(root, "Gemfile"))

            setup

            expect(ran).to be_empty
            expect(out.string).to match(/you +Gemfile +there is none\. Add runtime_analysis however this project/)
          end

          it "gives you the command when Bundler could not add it" do
            file("Gemfile", %(gem "rails"\n))
            described_class.new(out, root: root, path: bin, run: ->(*, **) { false }).call([])

            expect(out.string).to match(/you +Gemfile +run: bundle add runtime_analysis --group "development, test"/)
          end
        end

        it "runs as the binary starts it, with the arguments and where to print" do
          expect(described_class.command(["--print"], out)).to eq 0
          expect(out.string).to eq described_class.steps
        end

        describe "on a terminal" do
          let(:out) { Class.new(StringIO) { def tty? = true }.new }

          it "colours each status its own way" do
            rails_with_rspec
            FileUtils.rm(File.join(root, "spec/spec_helper.rb"))
            setup

            expect(out.string).to include(
              "  \e[2malready \e[0m Gemfile ", "  \e[1;32mdone    \e[0m config/initializers/",
              "  \e[33myou     \e[0m no spec_helper.rb", "  \e[36moptional\e[0m config/routes.rb "
            )
          end
        end

        describe "run with nothing but its arguments, as the binary runs it" do
          let(:here) { File.realpath(root) }

          around do |example|
            shell_path = ENV.fetch("PATH", nil)
            ENV["PATH"] = bin
            Dir.chdir(root) { example.run }
          ensure
            ENV["PATH"] = shell_path
          end

          it "sets up the directory it is run in, and has Bundler add the gem there" do
            file("Gemfile", %(gem "rake"\n))
            allow(Kernel).to receive(:system).and_return(true)

            described_class.command([], out)

            expect(out.string).to start_with("Setting up runtime_analysis in #{here} ")
            expect(Kernel).to have_received(:system)
              .with("bundle", "add", "runtime_analysis", "--group", "development, test", chdir: here)
          end

          it "becomes the agent it finds on the shell's PATH" do
            installed("claude")
            allow(Kernel).to receive(:exec)

            described_class.command(["--agent"], out)

            expect(Kernel).to have_received(:exec).with("claude", described_class.steps)
          end

          it "finds no agent in a shell that has no PATH" do
            ENV.delete("PATH")

            described_class.command(["--agent"], out)

            expect(out.string).to start_with("No coding agent found on your PATH.")
          end
        end

        describe "the steps" do
          it "are printed with --print, for a person or an agent to follow, and change nothing" do
            rails_with_rspec

            expect(setup("--print")).to eq 0
            expect(out.string).to start_with("# Set up runtime_analysis\n")
            expect(File).not_to exist(File.join(root, "config/initializers/runtime_analysis.rb"))
          end

          it "connect Claude Code the way the binary and the site say to, for every project and as `ra`" do
            setup("--print")

            expect(out.string).to include("\nclaude mcp add --scope user ra -- ra mcp\n")
          end

          it "name what the gem really answers to" do
            setup("--print")

            expect(out.string).to include('require "runtime_analysis/rspec"', 'require "runtime_analysis/minitest"',
                                          "RUNTIME_ANALYSIS_ENABLED=1", "RuntimeAnalysis.start!", "-- ra mcp",
                                          "\nra verify_mock spec", "`ra lsp`", "RUNTIME_ANALYSIS_LICENCE")
          end

          it "say how to mount the stats endpoint behind a guard the app already has, or one of its own" do
            setup("--print")

            expect(out.string).to include("mount RuntimeAnalysis::Web", "Sidekiq::Web", "Rack::Auth::Basic",
                                          "Rails.env.development?", "ask before you add the route")
          end
        end

        describe "handing over to a coding agent with --agent" do
          it "starts Claude Code in the project with the steps as its first prompt" do
            installed("claude")

            expect(setup("--agent")).to eq 0
            expect(started).to eq [["claude", described_class.steps]]
            expect(out.string).to include("Starting Claude Code", "ra setup --print")
            expect(out.string).not_to include("Also found")
          end

          context "with more than one directory on the PATH" do
            let(:path) { [File.join(root, "empty"), bin].join(Platform.search_path_separator) }

            it "finds an agent in any of them" do
              installed("claude")

              setup("--agent")

              expect(started.first.first).to eq "claude"
            end
          end

          it "gives the one line to paste to an agent it cannot start with a prompt" do
            installed("codex")

            setup("--agent")

            expect(started).to be_empty
            expect(out.string).to eq "Codex is installed. Start it in this directory and give it this:\n\n" \
                                     "  Run `ra setup --print` and follow the steps it prints.\n"
          end

          it "starts the one it can when there are several, and uses the one named" do
            installed("claude", "codex", "gemini")

            setup("--agent")
            expect(started.first.first).to eq "claude"
            expect(out.string).to include("Also found: Codex, Gemini CLI")

            started.clear
            setup("--agent", "codex")
            expect(started).to be_empty
            expect(out.string).to include("Codex is installed")
          end

          it "takes the word after --agent for the name, wherever the two sit among the arguments" do
            installed("claude", "codex")

            setup("--agent", "codex", "--verbose")
            setup("--verbose", "--agent", "codex")

            expect(started).to be_empty
            expect(out.string.scan("Codex is installed").size).to eq 2
          end

          it "does not take the option that follows for the agent's name" do
            installed("claude", "codex")

            setup("--agent", "--print-nothing")

            expect(started.first.first).to eq "claude"
          end

          it "refuses an agent that is not installed" do
            expect { setup("--agent", "aider") }.to raise_error(ArgumentError, /aider is not on your PATH/)
          end

          it "prints the steps when no agent is installed" do
            setup("--agent")

            expect(out.string)
              .to eq "No coding agent found on your PATH. These are the steps:\n\n#{described_class.steps}"
          end

          it "does not count a file that cannot be run" do
            file("bin-on-path/claude")

            setup("--agent")

            expect(started).to be_empty
          end
        end
      end

      RSpec.describe "the Neovim plugin the steps link from the installed gem" do
        it "is in the packaged gem" do
          gemspec = File.join(Platform.gem_root, "runtime_analysis.gemspec")
          packaged = RubyParsing.specification_at(gemspec).files

          expect(packaged).to include("editor/nvim/lua/runtime_analysis/menu.lua", "editor/nvim/README.md")
        end
      end
    end
  end
end
