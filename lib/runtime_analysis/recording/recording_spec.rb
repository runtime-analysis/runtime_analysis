# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "runtime_analysis"
require "runtime_analysis/recording"

module RuntimeAnalysis
  module Recording
    RSpec.describe Recording do
      let(:dir) { Dir.mktmpdir }
      let(:configuration) { Trace.configuration.tap { |config| config.recording_dir = dir } }
      let(:logger) { double(finish!: nil) }

      before { allow(Sink).to receive(:build).with(configuration).and_return(logger) }

      after { FileUtils.rm_rf(dir) }

      it "opens a recording: answers the sink built for the configuration" do
        expect(described_class.open(configuration)).to equal logger
      end

      it "opens a recording: writes this process's run beside it" do
        described_class.open(configuration)

        expect(described_class.runs(dir).keys).to eq [Process.pid]
      end

      it "closes a recording: finishes the sink" do
        described_class.open(configuration)
        described_class.close(configuration, logger, [], described_class.unreported)

        expect(logger).to have_received(:finish!)
      end

      it "closes a recording: pins the content of each file recorded from" do
        described_class.open(configuration)
        described_class.close(configuration, logger, [__FILE__], described_class.unreported)

        pinned = described_class.runs(dir).fetch(Process.pid).sources
        expect(pinned).to eq(__FILE__ => IO.popen(["git", "hash-object", __FILE__], &:read).strip)
      end

      it "closes a recording: says how many trees the run started, and when it was last seen recording" do
        described_class.open(configuration)
        seen = described_class.unreported
        seen.tree("GET /books")
        described_class.close(configuration, logger, [], seen)

        run = described_class.runs(dir).fetch(Process.pid)
        expect([run.trees, run.sources]).to eq [{ spec: 0, run: 1, unknown: 0 }, {}]
        expect(Time.iso8601(run.ended_at)).to be_within(60).of(Time.now)
      end

      context "when a minute of recording has passed" do
        before do
          allow(Platform).to receive(:monotonic_seconds).and_return(0, 60)
          described_class.open(configuration)
        end

        it "tells the run's manifest of the trees counted for a configuration, as a server never closes" do
          described_class.seen(configuration).tree("GET /books")

          expect(described_class.runs(dir).fetch(Process.pid).entry_points).to eq 1
        end

        it "tells nobody of the trees counted where no run is named" do
          expect(described_class.unreported.tree("GET /books")).to be_nil
          expect(described_class.runs(dir).fetch(Process.pid).entry_points).to be_nil
        end
      end

      context "with errors-only recording, where a healthy request writes nothing" do
        before do
          configuration.errors_only = true
          described_class.open(configuration)
        end

        it "counts no tree and names no entry point, and still says when the run ended" do
          seen = described_class.seen(configuration)
          seen.tree("GET /books")
          described_class.close(configuration, logger, [], seen)

          run = described_class.runs(dir).fetch(Process.pid)
          expect([run.trees, run.entry_points, run.run_entry_points]).to eq [nil, nil, nil]
          expect(Time.iso8601(run.ended_at)).to be_within(60).of(Time.now)
        end
      end

      it "tells the run's manifest which methods the recorder never wrapped" do
        described_class.open(configuration)
        described_class.never_wrapped(configuration, [{ class: "Lesson", method: :title }])

        manifest = JSON.parse(File.read(File.join(dir, "run.#{Process.pid}.json")))
        expect(manifest.fetch("never_wrapped"))
          .to eq("count" => 1, "methods" => [{ "class" => "Lesson", "method" => "title" }])
      end

      it "reads no runs from a directory nothing was recorded into" do
        expect(described_class.runs(dir)).to eq({})
      end

      it "builds a run from its fields" do
        run = described_class.run(tier: 4, environment: "test")

        expect([run.tier, run.environment, run.pid]).to eq [4, "test", nil]
      end

      it "numbers each kind of row as the format writes it" do
        names = %i[dict call_before_paths return kwargs unwind entry path call answered format held
                   inner_entry]

        expect(names.map { |name| described_class.opcode(name) }).to eq [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
      end

      it "refuses a row kind the format does not have" do
        expect { described_class.opcode(:telemetry) }.to raise_error(KeyError)
      end

      it "gives specs the same numbers by op(name)" do
        expect(op(:call)).to eq described_class.opcode(:call)
      end

      it "accepts a recording in a format this gem reads" do
        expect(described_class.check_format(0)).to be_nil
      end

      it "refuses a recording in a newer format, naming both versions" do
        expect { described_class.check_format(10_000) }
          .to raise_error(described_class.newer_format, /format 10000.*reads up to format \d+/)
      end

      it "names the error it refuses a newer format with, so a caller can rescue that one alone" do
        refused = begin
          described_class.check_format(10_000)
        rescue StandardError => e
          e
        end

        expect(refused).to be_a(described_class.newer_format)
        expect(described_class.newer_format).not_to eq StandardError
      end

      it "heads a file with the format row and the version it is written in" do
        expect(described_class.format_header).to eq [9, 1]
      end

      it "identifies content as git does a blob" do
        expect(described_class.blob_id("hello\n")).to eq "ce013625030ba8dba906f756967f9e9ca394464a"
      end

      it "identifies content as the repository of a given id does" do
        expect(described_class.blob_id("hello\n", like: "0" * 64))
          .to eq "2cf8d83d9ee29543b34a87727421fdecb7e3f3a183d337639025de576db9ebb4"
      end

      it "answers the encoder of where an error was raised" do
        ids = described_class.raise_ids.of(["a.rb", 3], [nil, nil], &:upcase)

        expect(ids).to eq ["A.RB", 3, -1, -1]
      end
    end
  end
end
