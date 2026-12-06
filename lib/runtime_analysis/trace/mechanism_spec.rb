# frozen_string_literal: true

require "runtime_analysis/trace/mechanism"

module RuntimeAnalysis
  module Trace
    module Mechanism
      RSpec.describe Mechanism do
        it "stands the C wrapper in front of a method by default" do
          expect(described_class.wrapper(:native, tier: 1)).to be_an_instance_of Wrapper
        end

        it "stands a wrapper written in Ruby in front of a method when asked" do
          expect(described_class.wrapper(:ruby, tier: 2)).to be_an_instance_of RubyWrapper
        end

        it "stands the pure wrapper in front of a method for a Ruby without the extension" do
          expect(described_class.wrapper(:pure, tier: 1)).to be_an_instance_of PureWrapper
        end

        it "gives the tracer the entries every mechanism's wrappers call back into" do
          expect(described_class.entries).to eq [NativeSync, NativeAsks, BlockEntries]
          expect(Trace.singleton_class).to include(*described_class.entries)
        end

        it "names the mechanisms there are when given one there is not" do
          expect { described_class.wrapper(:hook, tier: 1) }
            .to raise_error(ArgumentError, "mechanism must be one of :native, :ruby, :pure, not :hook")
        end
      end
    end
  end
end
