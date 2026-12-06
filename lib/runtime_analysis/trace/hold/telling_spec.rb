# frozen_string_literal: true

require "runtime_analysis/trace"

module RuntimeAnalysis
  module Trace
    class Hold
      RSpec.describe Telling do
        subject(:telling) { described_class.new(true) }

        let(:untold) do
          "runtime_analysis: error_signal is :tracker, and an exception left a request before anything " \
            "called RuntimeAnalysis.reported. If your tracker ignored that error, nothing is wrong. If it " \
            "reported it, no failed request is being kept: " \
            "https://www.runtimeanalyz.ing/configuration#your-error-tracker\n"
        end
        let(:outside) do
          "runtime_analysis: RuntimeAnalysis.reported was called with no request open, so nothing was kept " \
            "and no nil could be traced. Either the error was reported outside any request, or a job " \
            "runner needs RuntimeAnalysis.job around each job, for which Sidekiq has the " \
            "runtime_analysis-sidekiq gem: " \
            "https://www.runtimeanalyz.ing/configuration#errors-only-recording. Later ones are counted in " \
            "RuntimeAnalysis.stats[:reported_outside_request] and not reported.\n"
        end

        describe "of a request an exception left and nothing kept" do
          it "says once on stderr that the tracker has told it of nothing" do
            expect { 2.times { telling.untold } }.to output(untold).to_stderr
          end

          it "says nothing once the tracker has told it of an error" do
            telling.told

            expect { telling.untold }.not_to output.to_stderr
          end

          it "says nothing for a hold nobody configured" do
            expect { described_class.new(false).untold }.not_to output.to_stderr
          end
        end

        describe "of a report that came with no request open" do
          it "says so on stderr the first time" do
            expect { telling.outside }.to output(outside).to_stderr
          end

          it "says so once on stderr, and counts each" do
            expect { 2.times { telling.outside } }.to output(outside).to_stderr
            expect(telling.unplaced).to eq 2
          end

          it "counts it and says nothing for a hold nobody configured" do
            quiet = described_class.new(false)

            expect { quiet.outside }.not_to output.to_stderr
            expect(quiet.unplaced).to eq 1
          end

          it "has counted none to begin with" do
            expect(telling.unplaced).to eq 0
          end
        end
      end
    end
  end
end
