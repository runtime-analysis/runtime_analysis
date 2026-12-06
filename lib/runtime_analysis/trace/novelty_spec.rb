# frozen_string_literal: true

require "runtime_analysis/trace/novelty"

module RuntimeAnalysis
  module Trace
    RSpec.shared_examples "a novelty gate" do
      subject(:novelty) { described_class.new(resample: 3) }

      it "records the first sighting of a path" do
        expect(novelty.record?(:a)).to be true
      end

      it "skips an immediate repeat of a seen path" do
        novelty.record?(:a)
        expect(novelty.record?(:a)).to be false
      end

      it "records each distinct path as novel" do
        expect(novelty.record?(:a)).to be true
        expect(novelty.record?(:b)).to be true
      end

      it "keeps a trickle on a repeated path via resampling" do
        novelty.record?(:a)
        results = 5.times.map { novelty.record?(:a) }
        expect(results).to eq [false, false, true, false, false]
      end

      it "re-arms the resample counter each time novelty appears" do
        novelty.record?(:a)
        novelty.record?(:a)
        novelty.record?(:b)
        expect(novelty.record?(:b)).to be false
      end

      it "keeps one repeat in 64 unless told how many" do
        novelty = described_class.new
        novelty.record?(:a)

        expect(Array.new(64) { novelty.record?(:a) }).to eq [*[false] * 63, true]
      end

      it "takes a new rate from the next call on, one already overdue by it included" do
        novelty = described_class.new(resample: 100)
        5.times { novelty.record?(:a) }
        novelty.resample = 3

        expect(novelty.record?(:a)).to be true
      end

      it "tells a route whose hash is 0 from one it has never met" do
        expect([novelty.record?(0), novelty.record?(0), novelty.record?(1)]).to eq [true, false, true]
      end

      it "still knows every route once it has met thousands" do
        novelty = described_class.new(resample: 1_000_000)
        routes = Array.new(3_000) { |n| (n * 7_919) + 1 }

        expect(routes.map { |route| novelty.record?(route) }).to all(be true)
        expect(routes.map { |route| novelty.record?(route) }).to all(be false)
        expect([novelty.recorded, novelty.skipped]).to eq [3_000, 3_000]
      end

      it "answers on a thread that has recorded nothing" do
        expect(Thread.new { [novelty.record?(:a), novelty.record?(:a)] }.value).to eq [true, false]
      end

      it "tracks recorded and skipped counts" do
        novelty.record?(:a)
        novelty.record?(:a)
        expect(novelty.recorded).to eq 1
        expect(novelty.skipped).to eq 1
      end
    end

    RSpec.describe Novelty do
      include_examples "a novelty gate"

      it "tells ObjectSpace of the routes it holds as well as itself", :extension do
        require "objspace"
        novelty = described_class.new
        empty = ObjectSpace.memsize_of(novelty)
        3_000.times { |route| novelty.record?(route) }

        expect(empty).to be_positive
        expect(ObjectSpace.memsize_of(novelty) - empty).to be >= 3_000 * 8
      end
    end

    RSpec.describe Pure.novelty do
      include_examples "a novelty gate"
    end
  end
end
