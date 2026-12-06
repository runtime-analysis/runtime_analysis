# frozen_string_literal: true

require "runtime_analysis/trace/configuration"

module RuntimeAnalysis
  module Trace
    class Configuration
      RSpec.describe Tier do
        it "numbers each tier by name" do
          expect(%i[calls classes objects raises].map { |name| described_class.number(name) }).to eq [1, 2, 3, 4]
        end

        it "takes a name as a string, however it is cased or spaced, and a number as a string" do
          expect(described_class.number("Objects")).to eq 3
          expect(described_class.number("4")).to eq 4
          expect(described_class.number(" raises\n")).to eq 4
        end

        it "takes a number as it is" do
          expect(described_class.number(2)).to eq 2
        end

        it "names a number" do
          expect(described_class.name_of(4)).to eq :raises
        end

        it "refuses what is neither a tier's name nor its number, naming them all" do
          expect { described_class.number("deep") }
            .to raise_error(ArgumentError,
                            'tier must be one of :calls (1), :classes (2), :objects (3), :raises (4), not "deep"')
          expect { described_class.number(5) }.to raise_error(ArgumentError)
          expect { described_class.name_of(0) }
            .to raise_error(ArgumentError,
                            "tier must be one of :calls (1), :classes (2), :objects (3), :raises (4), not 0")
        end
      end
    end
  end
end
