# frozen_string_literal: true

module RuntimeAnalysis
  module Native
    RSpec.describe RotationPolicy do
      describe "#roll? in :any (OR) mode" do
        subject(:policy) { described_class.new(max_bytes: "1K", max_age: 60, max_trees: 100, mode: :any) }

        it "rolls when any single threshold is reached" do
          expect(policy.roll?(bytes: 2048, age: 1, trees: 1)).to be true
          expect(policy.roll?(bytes: 1, age: 61, trees: 1)).to be true
          expect(policy.roll?(bytes: 1, age: 1, trees: 100)).to be true
        end

        it "does not roll while every threshold is below its limit" do
          expect(policy.roll?(bytes: 1023, age: 59, trees: 99)).to be false
        end
      end

      describe "#roll? in :all (AND) mode" do
        subject(:policy) { described_class.new(max_bytes: "1K", max_trees: 100, mode: :all) }

        it "rolls only once every set threshold is reached" do
          expect(policy.roll?(bytes: 2048, age: 999, trees: 99)).to be false
          expect(policy.roll?(bytes: 2048, age: 999, trees: 100)).to be true
        end
      end

      describe "#roll? and which thresholds count" do
        it "ignores unset thresholds" do
          policy = described_class.new(max_trees: 10, mode: :any)
          expect(policy.roll?(bytes: 10**9, age: 10**9, trees: 9)).to be false
          expect(policy.roll?(bytes: 0, age: 0, trees: 10)).to be true
        end

        it "never rolls when no thresholds are configured" do
          %i[any all].each do |mode|
            policy = described_class.new(mode: mode)
            expect(policy.roll?(bytes: 10**9, age: 10**9, trees: 10**9)).to be false
          end
        end
      end

      it "defaults to :any" do
        policy = described_class.new(max_bytes: "1K")
        expect(policy.roll?(bytes: 1024, age: 0, trees: 0)).to be true
      end

      it "refuses a mode it does not know, such as a mistyped one, and names the modes there are" do
        expect { described_class.new(max_bytes: "1K", mode: :al) }
          .to raise_error(ArgumentError, "unknown rotation mode :al, use :any or :all")
      end

      it "refuses the mistyped mode of a policy with no limits too, before a limit is added to it" do
        expect { described_class.new(mode: "all") }
          .to raise_error(ArgumentError, 'unknown rotation mode "all", use :any or :all')
      end

      it "accepts human byte sizes for max_bytes" do
        policy = described_class.new(max_bytes: "1M")
        expect(policy.roll?(bytes: 1024 * 1024, age: 0, trees: 0)).to be true
        expect(policy.roll?(bytes: 1024 * 1024 - 1, age: 0, trees: 0)).to be false
      end
    end
  end
end
