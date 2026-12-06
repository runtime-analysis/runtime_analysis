# frozen_string_literal: true

require "runtime_analysis/recording"

module RuntimeAnalysis
  module Recording
    RSpec.describe Seen do
      subject(:seen) { described_class.new(clock: -> { time }) { |tally| beats << tally.to_h } }

      let(:beats) { [] }
      let(:time) { 100 }

      def trees(seen) = seen.to_h.fetch("trees")

      it "has seen nothing before a tree starts" do
        expect(seen.to_h).to eq("trees" => { "spec" => 0, "run" => 0, "unknown" => 0 }, "entry_points" => 0,
                                "run_entry_points" => {}, "entry_points_capped" => false)
      end

      it "answers with the counts as they stood, whatever starts afterwards" do
        before = seen.to_h
        seen.tree(nil)

        expect(before.fetch("trees")).to eq("spec" => 0, "run" => 0, "unknown" => 0)
      end

      it "counts without telling anyone when nobody asked to be told" do
        quiet = described_class.new(every: 0)

        expect([quiet.tree("GET /books"), trees(quiet).fetch("run")]).to eq [nil, 1]
      end

      it "counts nothing and has nothing to say where a healthy request must leave no trace" do
        nothing = described_class.nothing

        expect([nothing.tree("GET /books"), nothing.to_h]).to eq [nil, {}]
      end

      it "counts a tree an example stamped as a spec tree, under spec/, under test/ or beside its code" do
        ["spec/models/book_spec.rb:12", "./test/book_test.rb:3", "app/models/book_spec.rb:7",
         "app/models/book_test.rb:9"].each { |entry| seen.tree(entry) }

        expect(trees(seen)).to eq("spec" => 4, "run" => 0, "unknown" => 0)
      end

      it "counts a tree with any other entry point as a run, and one with none as unknown" do
        seen.tree("GET /books (BooksController#index)")
        seen.tree("spec_helper loaded elsewhere")
        seen.tree(nil)

        expect(trees(seen)).to eq("spec" => 0, "run" => 2, "unknown" => 1)
      end

      it "counts the distinct entry points, and names the ones that ran the app with their trees" do
        seen.tree("spec/a_spec.rb:1")
        2.times { seen.tree("GET /books") }
        seen.tree("MailJob")
        seen.tree(nil)

        expect(seen.to_h).to include("entry_points" => 3, "run_entry_points" => { "GET /books" => 2, "MailJob" => 1 },
                                     "entry_points_capped" => false)
      end

      context "when more entry points arrive than it keeps" do
        subject(:seen) { described_class.new(limit: 2) { nil } }

        before { ["GET /a", "GET /b", "GET /c", "GET /a", "GET /c"].each { |entry| seen.tree(entry) } }

        it "keeps counting the ones it has, counts every tree, and says some were left out" do
          expect(seen.to_h).to eq("trees" => { "spec" => 0, "run" => 5, "unknown" => 0 }, "entry_points" => 2,
                                  "run_entry_points" => { "GET /a" => 2, "GET /b" => 1 },
                                  "entry_points_capped" => true)
        end
      end

      it "keeps ten thousand entry points unless told another number" do
        10_001.times { |number| seen.tree("GET /#{number}") }

        expect(seen.to_h).to include("entry_points" => 10_000, "entry_points_capped" => true)
      end

      it "says nothing was left out at exactly as many entry points as it keeps" do
        seen = described_class.new(limit: 1) { nil }
        2.times { seen.tree("GET /a") }

        expect(seen.to_h).to include("entry_points" => 1, "entry_points_capped" => false)
      end

      context "when a minute has passed since the last report" do
        let(:clock) { [100, 159, 160, 161, 219, 220].each }

        it "reports what it has seen, the tree that made it due included, and waits another minute" do
          seen = described_class.new(clock: -> { clock.next }) { |tally| beats << tally.to_h.fetch("trees")["run"] }
          5.times { seen.tree("GET /books") }

          expect(beats).to eq [2, 5]
        end
      end

      it "reports as often as it is told to" do
        clock = [0, 4, 5].each
        seen = described_class.new(every: 5, clock: -> { clock.next }) { beats << :beat }
        2.times { seen.tree(nil) }

        expect(beats).to eq [:beat]
      end

      it "reads the time from a clock that only goes forwards" do
        allow(Platform).to receive(:monotonic_seconds).and_return(0, 60)
        seen = described_class.new { beats << :beat }
        seen.tree(nil)

        expect(beats).to eq [:beat]
      end

      context "when the process forks, as a server does for each worker" do
        subject(:seen) { described_class.new { |tally| beats << tally.to_h.fetch("run_entry_points") } }

        before do
          allow(Process).to receive(:pid).and_return(100)
          seen.tree("GET /before")
          allow(Process).to receive(:pid).and_return(200)
        end

        it "counts the worker's trees from none, and reports at its first so the worker has a manifest" do
          seen.tree("GET /after")

          expect(beats).to eq [{ "GET /after" => 1 }]
        end

        it "reports the fork once, then when a report is next due" do
          2.times { seen.tree("GET /after") }

          expect([beats, seen.to_h.fetch("run_entry_points")]).to eq [[{ "GET /after" => 1 }], { "GET /after" => 2 }]
        end

        it "keeps no more entry points in the worker than it was told to keep" do
          seen = described_class.new(limit: 1)
          allow(Process).to receive(:pid).and_return(300)
          2.times { |number| seen.tree("GET /#{number}") }

          expect(seen.to_h).to include("entry_points" => 1, "entry_points_capped" => true)
        end
      end

      context "with threads counting at once" do
        let(:lock) { instance_double(Mutex) }
        let(:seen) { described_class.new(lock: lock) { nil } }

        it "counts a tree only while it holds the lock" do
          allow(lock).to receive(:synchronize)
          seen.tree("GET /books")
          allow(lock).to receive(:synchronize).and_yield

          expect(trees(seen)).to eq("spec" => 0, "run" => 0, "unknown" => 0)
        end

        it "reads the counts only while it holds the lock" do
          allow(lock).to receive(:synchronize).and_return(:read_under_lock)

          expect(seen.to_h).to eq :read_under_lock
        end

        it "reports outside the lock, so a slow disk holds up no other thread" do
          held = false
          allow(lock).to receive(:synchronize) { |&counting| (held = true) && counting.call.tap { held = false } }
          seen = described_class.new(lock: lock, every: 0) { beats << held }
          seen.tree(nil)

          expect(beats).to eq [false]
        end
      end
    end
  end
end
