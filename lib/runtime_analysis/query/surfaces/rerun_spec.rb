# frozen_string_literal: true

require "stringio"
require "runtime_analysis/query"
require "support/synthetic_graph"
require "runtime_analysis/query/surfaces/cli"
require "runtime_analysis/query/surfaces/rerun"

module RuntimeAnalysis
  module Query
    module Surfaces
      RSpec.describe Rerun do
        let(:files) { { "Scheduler" => "app/scheduler.rb", "Catalog" => "lib/catalog.rb" } }
        let(:graph) do
          Index.synthetic.build(files: files, trees: [
                                  { spec: true, site: "spec/scheduler_spec.rb", line: 4,
                                    calls: [{ call: "Scheduler#advance", calls: [{ call: "Catalog.find" }] }] },
                                  { spec: true, site: "spec/catalog_spec.rb", line: 9,
                                    calls: [{ call: "Catalog.find" }] },
                                  { spec: true, site: "spec/gone_spec.rb", line: 2, calls: [{ call: "Catalog.find" }] }
                                ])
        end
        let(:ran) { [] }
        let(:passes) { true }
        let(:run) { ->(env, *command, **options) { ran << [env, command, options] && passes } }
        let(:out) { StringIO.new }
        let(:recording_on) { { "RUNTIME_ANALYSIS_ENABLED" => "1" } }
        let(:environment) do
          Record.environment(Index.synthetic.root, "rec").tap { allow(_1).to receive(:to_h).and_return(recording_on) }
        end

        let(:recording) { -> { graph } }

        subject(:rerun) do
          described_class.new(recording, Index.synthetic.project, environment: environment, out: out, run: run)
        end

        before do
          allow(File).to receive(:exist?).and_call_original
          %w[scheduler catalog].each do |name|
            allow(File).to receive(:exist?).with("#{Index.synthetic.root}/spec/#{name}_spec.rb").and_return(true)
          end
        end

        def command
          ran.first[1]
        end

        it "runs the examples that reached the file, with recording switched on, from the project's root" do
          status = rerun.call("app/scheduler.rb")

          env, _, how = ran.first
          expect(command).to eq %w[bundle exec rspec spec/scheduler_spec.rb:4]
          expect(env).to eq recording_on
          expect(environment).to have_received(:to_h).with("rerun")
          expect(how).to eq(chdir: Index.synthetic.root)
          expect(status).to eq 0
        end

        it "says what it is about to record" do
          rerun.call("lib/catalog.rb")
          rerun.call("app/scheduler.rb")

          expect(out.string).to eq "ra: recording 2 examples that reach lib/catalog.rb\n" \
                                   "ra: recording 1 example that reaches app/scheduler.rb\n"
        end

        it "leaves out an example whose spec file is gone, and runs the smallest first" do
          rerun.call("lib/catalog.rb")

          expect(command.last(2)).to eq %w[spec/catalog_spec.rb:9 spec/scheduler_spec.rb:4]
        end

        it "runs a spec file whole, since it may hold examples no run has seen" do
          rerun.call("spec/catalog_spec.rb")

          expect(command.last).to eq "spec/catalog_spec.rb"
          expect(out.string).to eq "ra: recording spec/catalog_spec.rb\n"
        end

        it "takes a file for a spec by its name or by the directory it is in" do
          %w[lib/catalog_spec.rb spec/support/shared.rb test/test_helper.rb].each { |file| rerun.call(file) }

          expect(ran.map { |_, command, _| command.last })
            .to eq %w[lib/catalog_spec.rb spec/support/shared.rb test/test_helper.rb]
        end

        context "with runs of several sizes and kinds that reached the file" do
          let(:through) { { call: "Scheduler#advance", calls: [{ call: "Catalog.find" }] } }
          let(:graph) do
            Index.synthetic.build(files: files, trees: [
                                    { spec: true, site: "./spec/mid_spec.rb", line: 7, calls: [through] },
                                    { spec: true, site: "spec/long_spec.rb", line: 12,
                                      calls: [{ call: "Scheduler#advance", calls: [through] }] },
                                    { spec: true, site: "spec/short_spec.rb", line: 3, count: 2,
                                      calls: [{ call: "Catalog.find" }] },
                                    { spec: true, site: "script/import.rb", calls: [{ call: "Catalog.find" }] }
                                  ])
          end

          before do
            %w[spec/long_spec.rb spec/mid_spec.rb spec/short_spec.rb script/import.rb].each do |file|
              allow(File).to receive(:exist?).with("#{Index.synthetic.root}/#{file}").and_return(true)
            end
          end

          it "runs each example once, the smallest first, and no run that was not an example" do
            rerun.call("lib/catalog.rb")

            expect(command).to eq %w[bundle exec rspec spec/short_spec.rb:3 spec/mid_spec.rb:7 spec/long_spec.rb:12]
          end
        end

        context "when nothing has been recorded yet" do
          let(:recording) { -> { raise Errors.missing_file, "tmp/runtime_analysis" } }

          it "still runs a spec file, which needs no recording to find its examples" do
            expect(rerun.call("spec/catalog_spec.rb")).to eq 0
            expect(command.last).to eq "spec/catalog_spec.rb"
          end
        end

        it "takes the file as a full path too" do
          rerun.call("#{Index.synthetic.root}/app/scheduler.rb")

          expect(command.last).to eq "spec/scheduler_spec.rb:4"
        end

        it "runs another command when given one" do
          rerun.call("app/scheduler.rb", %w[bin/rails test])

          expect(command).to eq %w[bin/rails test spec/scheduler_spec.rb:4]
        end

        context "when an example fails" do
          let(:passes) { false }

          it "exits as the run did" do
            expect(rerun.call("app/scheduler.rb")).to eq 1
          end
        end

        describe ".command" do
          let(:asked) { [] }
          let(:kept) { "#{Index.synthetic.root}/rec" }
          let(:graphs) do
            Struct.new(:graph, :asked) { def load(recording) = graph.tap { asked << recording } }.new(graph, asked)
          end
          let(:options) { %W[--root #{Index.synthetic.root} --recording #{kept}] }

          before { allow(Kernel).to receive(:system).and_return(true) }

          def typed(*argv)
            described_class.command(argv, Cli.command_line, graphs, out)
          end

          it "reruns the examples that reach the file, recording into the project's recording" do
            expect(typed("app/scheduler.rb", "lib/catalog.rb", *options)).to eq 0

            expect(asked).to eq [kept]
            expect(out.string).to eq "ra: recording 1 example that reaches app/scheduler.rb\n"
            expect(Kernel).to have_received(:system).with(
              hash_including("RUNTIME_ANALYSIS_OUTPUT" => kept, "RUNTIME_ANALYSIS_LABEL" => "rerun"),
              "bundle", "exec", "rspec", "spec/scheduler_spec.rb:4", chdir: Index.synthetic.root
            )
          end

          it "hands the examples to the command typed after --" do
            typed("app/scheduler.rb", *options, "--", "bin/rails", "test")

            expect(Kernel).to have_received(:system)
              .with(Hash, "bin/rails", "test", "spec/scheduler_spec.rb:4", chdir: Index.synthetic.root)
          end

          it "needs a file, which a command after -- is not" do
            expect { typed("--", "bin/rails", "test") }.to raise_error(ArgumentError, "rerun needs a file")
            expect(Kernel).not_to have_received(:system)
          end
        end

        it "runs nothing and says so when no recorded example reaches the file" do
          status = rerun.call("app/unreached.rb")

          expect([status, ran]).to eq [1, []]
          expect(out.string).to eq "ra: no recorded example reaches app/unreached.rb\n"
        end
      end
    end
  end
end
