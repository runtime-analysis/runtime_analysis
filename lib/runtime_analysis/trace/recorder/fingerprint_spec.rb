# frozen_string_literal: true

require "runtime_analysis/trace/recorder/fingerprint"

module RuntimeAnalysis
  module Trace
    class Recorder
      RSpec.describe Fingerprint do
        let(:by_identity) { 0 }
        let(:by_print) { 1 }
        let(:hostile) do
          Class.new(String) do
            def hash = raise("hash was sent")
            def bytesize = raise("bytesize was sent")
            def class = raise("class was sent")
            def self.hash = raise("the class's hash was sent")
          end
        end

        it "prints equal Strings that are different objects alike" do
          expect(described_class.of(+"tea")).to eq(described_class.of(+"tea"))
        end

        it "prints a frozen String as its unfrozen twin" do
          expect(described_class.of("tea")).to eq(described_class.of(+"tea"))
        end

        it "tells different Strings apart" do
          expect(described_class.of("tea")).not_to eq(described_class.of("tee"))
        end

        it "tells 1, 1.0, \"1\" and :\"1\" apart" do
          prints = [1, 1.0, "1", :"1"].map { |value| described_class.of(value) }

          expect(prints.uniq.size).to eq(4)
        end

        it "prints small values, nil and the booleans as a positive integer under 2**62" do
          [1, 2**70, -3, 1.5, :sym, nil, true, false, "x" * 128].each do |value|
            how, print = described_class.of(value)

            expect([how, print.between?(1, (2**62) - 1)]).to eq([by_print, true])
          end
        end

        it "prints a value as its hash mixed with its class's, under 2**62 and never 0" do
          mixed = [Kernel.instance_method(:hash).bind_call(String), "tea".hash].hash

          expect(described_class.of("tea")).to eq([by_print, (mixed % ((2**62) - 1)) + 1])
        end

        it "counts only those as small" do
          expect([[1], Object.new, 1..2].map { |value| described_class.small?(value) }).to eq([false, false, false])
        end

        it "tells nil, true and false apart" do
          expect([nil, true, false].map { |value| described_class.of(value) }.uniq.size).to eq(3)
        end

        it "gives a String longer than 128 bytes its identity" do
          long = "x" * 129

          expect(described_class.of(long)).to eq([by_identity, long.object_id])
        end

        it "counts a String's length in bytes" do
          wide = "é" * 65

          expect(described_class.of(wide)).to eq([by_identity, wide.object_id])
        end

        it "gives an Array its identity" do
          list = [1]

          expect(described_class.of(list)).to eq([by_identity, list.object_id])
        end

        it "prints a String subclass without sending it a message, apart from an equal String" do
          odd = hostile.new("tea")

          expect(described_class.of(odd)).to match([by_print, be_positive])
          expect(described_class.of(odd)).not_to eq(described_class.of("tea"))
        end

        it "gives any value its identity when asked for it" do
          tea = +"tea"

          expect(described_class.identity(tea)).to eq([by_identity, tea.object_id])
        end
      end
    end
  end
end
