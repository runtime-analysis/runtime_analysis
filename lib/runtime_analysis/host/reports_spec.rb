# frozen_string_literal: true

require "support/errors_only_app"
require "rake"

module RuntimeAnalysis
  module Host
    RSpec.describe Reports, mutant_expression: %w[RuntimeAnalysis::Host::Reports* RuntimeAnalysis.reported
                                                  RuntimeAnalysis.job RuntimeAnalysis.start_tracing
                                                  RuntimeAnalysis::Host.reported RuntimeAnalysis::Host.remembering
                                                  RuntimeAnalysis::Host.install_job_runners] do
      include ErrorsOnlyApp

      let(:tracker) do
        Struct.new(:report) do
          def new(inner)
            lambda do |env|
              inner.call(env)
            rescue StandardError => e
              report.call(e)
              raise
            end
          end
        end
      end

      let(:origins) { [] }
      let(:report) { ->(error) { RuntimeAnalysis.reported(error) { |origin| origins << origin } } }
      let(:served) { stack(tracker.new(report)) }

      around { |example| Dir.chdir(@dir) { example.run } }

      context "with the tracker as the signal" do
        before { start_recording(signal: :tracker) }

        it "keeps the request an error was reported in, and no other" do
          get(served, "/greeting")
          expect(get(served, "/title")).to be_a NoMethodError
          get(served, "/greeting")

          expect(kept_requests).to eq ["GET /title"]
        end

        it "hands the block where the nil came from" do
          get(served, "/title")

          expect(origins).to contain_exactly(
            a_hash_including(
              sentence: "`upcase` was called on nil returned by #{app_name}#nickname (app/ra_shop.rb:14), " \
                        "in #{app_name}#title, during GET /title",
              called: "upcase", raised_in: "#{app_name}#title", returned_by: "#{app_name}#nickname",
              request: "GET /title"
            )
          )
        end

        it "keeps the request of any other error, and hands the block nothing" do
          expect(get(served, "/gone")).to be_a app[:Gone]

          expect(origins).to be_empty
          expect(kept_requests).to eq ["GET /gone"]
        end

        it "does the same for an error the app rescued and reported itself" do
          status, = get(stack, "/handled", "report" => report)

          expect(status).to eq 200
          expect(origins.map { |origin| origin[:request] }).to eq ["GET /handled"]
          expect(kept_requests).to eq ["GET /handled"]
        end

        it "keeps nothing for an error nobody reported" do
          expect { expect(get(stack, "/title")).to be_a NoMethodError }.to output.to_stderr

          expect(segments).to be_empty
        end

        it "keeps nothing when it is told of something that is no exception" do
          get(stack, "/handled", "report" => ->(_error) { RuntimeAnalysis.reported("a nil, again") { origins << 1 } })
          get(stack, "/handled", "report" => ->(_error) { RuntimeAnalysis.reported(nil) { origins << 1 } })

          expect(origins).to be_empty
          expect(segments).to be_empty
        end

        it "keeps the request when no block is given" do
          get(stack, "/handled", "report" => ->(error) { RuntimeAnalysis.reported(error) })

          expect(kept_requests).to eq ["GET /handled"]
        end

        it "answers nil, whatever the block answers" do
          answers = []
          get(stack, "/handled", "report" => ->(error) { answers << RuntimeAnalysis.reported(error) { :done } })

          expect(answers).to eq [nil]
        end

        context "when the block raises" do
          after { Failsafe.reset }

          let(:report) { ->(error) { RuntimeAnalysis.reported(error) { raise KeyError, "no such context" } } }

          it "keeps the request, lets the app carry on, and says so once on stderr" do
            expect do
              2.times { expect(get(stack, "/handled", "report" => report).first).to eq 200 }
            end.to output(/\A.*block given to RuntimeAnalysis.reported.*KeyError at .*reports_spec.rb:\d+.*\n\z/)
              .to_stderr

            expect(RuntimeAnalysis.stats).to include(hook_errors: 2, errors: 0)
            expect(kept_requests).to eq ["GET /handled"]
          end

          it "leaves the recorder on, however often it raises" do
            expect do
              (Failsafe.limit + 1).times { get(stack, "/handled", "report" => report) }
            end.to output.to_stderr

            expect(RuntimeAnalysis.stats).to include(hook_errors: Failsafe.limit + 1, switched_off: false)
          end
        end

        context "when the recorder fails as it is told" do
          around do |example|
            Failsafe.reset
            Failsafe.strict = false
            example.run
          ensure
            Failsafe.strict = true
            Failsafe.reset
          end

          it "lets the tracker's callback carry on with nothing to add" do
            allow(Trace).to receive(:nil_origin).and_raise(KeyError)

            expect { expect(get(stack, "/handled", "report" => report).first).to eq 200 }
              .to output(/inside the recorder/).to_stderr
            expect(origins).to be_empty
          end
        end

        context "when nothing has told the recorder of an error" do
          it "says once on stderr that an exception left a request and nothing was kept" do
            expect { 2.times { get(stack, "/title") } }
              .to output(/\A.*error_signal is :tracker.*RuntimeAnalysis.reported.*\n\z/).to_stderr
          end

          it "says it of a request that fails after a job was kept, since a kept job is no tracker telling it" do
            expect { RuntimeAnalysis.job("TitleJob#perform") { app.call(env("/title")) } }.to raise_error(NoMethodError)

            expect { get(stack, "/title") }.to output(/error_signal is :tracker/).to_stderr
          end

          it "says nothing once it has been told of one" do
            get(stack, "/handled", "report" => report)

            expect { get(stack, "/title") }.not_to output.to_stderr
          end

          it "says nothing of a request that ended well" do
            expect { get(stack, "/greeting") }.not_to output.to_stderr
          end
        end
      end

      context "when the tracker reports an error with no request open, as from a job nothing made a job of" do
        before { start_recording(signal: :tracker) }

        let(:error) { NoMethodError.new("undefined method 'upcase' for nil") }

        it "says so once on stderr, and counts each in stats" do
          expect { 2.times { report.call(error) } }
            .to output(/\A.*RuntimeAnalysis.reported was called with no request open.*runtime_analysis-sidekiq.*\n\z/)
            .to_stderr
          expect(RuntimeAnalysis.stats).to include(reported_outside_request: 2)
          expect(origins).to be_empty
        end

        it "says nothing of an error whose job was kept as it ended" do
          failed = begin
            RuntimeAnalysis.job("GoneJob#perform") { app.call(env("/gone")) }
          rescue app[:Gone] => e
            e
          end

          expect { report.call(failed) }.not_to output.to_stderr
          expect(RuntimeAnalysis.stats).to include(reported_outside_request: 0)
        end

        it "counts none for a report inside a request" do
          get(stack, "/handled", "report" => report)

          expect(RuntimeAnalysis.stats).to include(reported_outside_request: 0)
        end
      end

      context "with a raise as the signal" do
        before { start_recording }

        it "takes a raise for the signal unless one is named" do
          expect(RuntimeAnalysis.configuration.error_signal).to eq :raise
        end

        it "keeps a request whose error was rescued and reported, which a raise alone would miss" do
          get(stack, "/handled", "report" => report)

          expect(kept_requests).to eq ["GET /handled"]
        end

        it "says nothing on stderr of an exception nobody reported" do
          expect { get(stack, "/title") }.not_to output.to_stderr
        end
      end

      describe "RuntimeAnalysis.job" do
        before { start_recording(signal: :tracker) }

        def run_job(path)
          RuntimeAnalysis.job("TitleJob#perform") { app.call(env(path)) }
        rescue StandardError => e
          e
        end

        it "keeps a job that raised, whatever the signal, and raises the job's own error" do
          expect(run_job("/title")).to be_a NoMethodError

          expect(kept_requests).to eq ["TitleJob#perform"]
        end

        it "hands a tracker told after the job has ended where its nil came from" do
          report.call(run_job("/title"))

          expect(origins).to contain_exactly(
            a_hash_including(called: "upcase", returned_by: "#{app_name}#nickname", request: "TitleJob#perform")
          )
        end

        it "hands it over all the same when the collector has run between the job's end and the telling" do
          failed = run_job("/title")
          GC.start
          report.call(failed)

          expect(origins).to contain_exactly(a_hash_including(called: "upcase", request: "TitleJob#perform"))
        end

        it "holds what it worked out for the newest sixty-four failed jobs, and lets the older go" do
          failed = Array.new(65) { run_job("/title") }
          GC.start
          report.call(failed.first)
          expect(origins).to be_empty

          report.call(failed[1])
          report.call(failed.last)
          expect(origins.size).to eq 2
        end

        it "remembers nothing of an error that is not a call on nil" do
          report.call(run_job("/gone"))

          expect(origins).to be_empty
          expect(kept_requests).to eq ["TitleJob#perform"]
        end

        it "raises the job's error without raising it again, which a program that mocks an error would hear" do
          heard = Class.new(StandardError) do
            singleton_class.attr_accessor :asked

            def backtrace
              self.class.asked += 1
              super
            end
          end
          asked = lambda do |&raising|
            heard.asked = 0
            begin
              raising.call
            rescue heard
              heard.asked
            end
          end

          alone = asked.call { raise heard }
          in_a_job = asked.call { RuntimeAnalysis.job("TitleJob#perform") { raise heard } }

          expect(in_a_job).to eq alone
        end

        it "keeps a job that a script error ended, as one a method not written yet does" do
          unwritten = lambda do
            RuntimeAnalysis.job("TitleJob#perform") do
              app.call(env("/greeting"))
              raise NotImplementedError
            end
          end

          expect(&unwritten).to raise_error(NotImplementedError)
          expect(kept_requests).to eq ["TitleJob#perform"]
        end

        it "keeps nothing of a job that a signal ended" do
          interrupted = lambda do
            RuntimeAnalysis.job("TitleJob#perform") do
              app.call(env("/greeting"))
              raise Interrupt
            end
          end

          expect(&interrupted).to raise_error(Interrupt)
          expect(segments).to be_empty
        end

        it "keeps nothing of a job that ended well while the program was handling an error of its own" do
          begin
            raise KeyError, "the program's own"
          rescue KeyError
            run_job("/greeting")
          end

          expect(segments).to be_empty
        end

        it "is what a rake task is, once errors-only recording has started" do
          failing = JobRunners.rake_task.define_task("titles:print") { app.call(env("/title")) }
          failing.application = Rake.with_application(&:itself)

          expect { failing.execute }.to raise_error(NoMethodError)
          expect(kept_requests).to eq ["rake titles:print"]
        end

        it "takes a job that has no name" do
          expect(RuntimeAnalysis.job { :done }).to eq :done
        end

        it "keeps nothing of a job that ended well, and hands back what it returned" do
          expect(run_job("/greeting")).to eq [200, {}, ["hello"]]

          expect(segments).to be_empty
        end
      end
    end
  end
end
