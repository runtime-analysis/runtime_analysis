# frozen_string_literal: true

require "tmpdir"
require "runtime_analysis/query/surfaces/record/environment"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Record
        RSpec.describe Environment, mutant_expression: ["RuntimeAnalysis::Query::Surfaces::Record::Environment*",
                                                        "RuntimeAnalysis::Query::Surfaces::Setup::Project#bundled?"] do
          let(:lib) { Platform.lib }
          let(:shell) { {} }
          let(:recording) { File.join(root, "tmp/runtime_analysis") }

          subject(:environment) { described_class.new(root, recording, env: shell) }

          around do |example|
            Dir.mktmpdir do |dir|
              @root = dir
              example.run
            end
          end

          attr_reader :root

          def write(file, text)
            File.write(File.join(root, file), text)
          end

          context "in a project that has not added the gem" do
            before { write("Gemfile.lock", "GEM\n  specs:\n    rails (8.1.4)\n") }

            it "loads the recorder into the command from the gem this ra runs from" do
              expect(environment.to_h("test")).to eq(
                "RUBYLIB" => lib, "RUBYOPT" => "-rruntime_analysis/inject", "RUNTIME_ANALYSIS_ROOT" => root,
                "RUNTIME_ANALYSIS_OUTPUT" => recording, "RUNTIME_ANALYSIS_TIER" => "4",
                "RUNTIME_ANALYSIS_LABEL" => "test", "DISABLE_SPRING" => "1"
              )
            end

            it "finds the file it names on the path it gives" do
              expect(File.exist?(File.join(lib, "runtime_analysis/inject.rb"))).to be true
            end

            context "when the shell already has Ruby options and a library path" do
              let(:shell) { { "RUBYOPT" => "-W0", "RUBYLIB" => "/opt/lib" } }

              it "keeps them, ahead of its own" do
                expect(environment.to_h).to include("RUBYOPT" => "-W0 -rruntime_analysis/inject",
                                                    "RUBYLIB" => "/opt/lib#{Platform.search_path_separator}#{lib}")
              end
            end

            it "gives no label when the run has none" do
              expect(environment.to_h).not_to include("RUNTIME_ANALYSIS_LABEL")
            end
          end

          context "in a project with no Gemfile at all" do
            it "loads the recorder into the command" do
              expect(environment).not_to be_set_up
              expect(environment.to_h).to include("RUBYOPT" => "-rruntime_analysis/inject")
            end
          end

          context "in a project set up with the gem" do
            before { write("Gemfile.lock", "PATH\n  specs:\n    runtime_analysis (0.0.1)\n") }

            it "switches on the project's own configuration and loads nothing into the command" do
              expect(environment.to_h("test")).to eq(
                "RUNTIME_ANALYSIS_ENABLED" => "1", "RUNTIME_ANALYSIS_OUTPUT" => recording,
                "RUNTIME_ANALYSIS_TIER" => "4", "RUNTIME_ANALYSIS_LABEL" => "test", "DISABLE_SPRING" => "1"
              )
            end
          end

          context "in a project whose Gemfile names the gem and has no lockfile yet" do
            before { write("Gemfile", %(gem "runtime_analysis", group: :test\n)) }

            it { is_expected.to be_set_up }
          end

          context "when the shell already sets a recording variable" do
            let(:shell) do
              { "RUNTIME_ANALYSIS_TIER" => "3", "RUNTIME_ANALYSIS_LABEL" => "nightly",
                "RUNTIME_ANALYSIS_OUTPUT" => "/elsewhere", "HOME" => "/home/dev" }
            end

            it "keeps the shell's value" do
              expect(environment.to_h("test")).to include(
                "RUNTIME_ANALYSIS_TIER" => "3", "RUNTIME_ANALYSIS_LABEL" => "nightly",
                "RUNTIME_ANALYSIS_OUTPUT" => "/elsewhere"
              )
            end

            it "passes on nothing else of the shell's" do
              expect(environment.to_h).not_to include("HOME")
            end
          end

          context "when it is given no shell to read" do
            subject(:environment) { described_class.new(root, recording) }

            around do |example|
              ENV["RUNTIME_ANALYSIS_TIER"] = "2"
              example.run
            ensure
              ENV.delete("RUNTIME_ANALYSIS_TIER")
            end

            it "keeps what the shell it runs in exports" do
              expect(environment.to_h).to include("RUNTIME_ANALYSIS_TIER" => "2")
            end
          end
        end
      end
    end
  end
end
