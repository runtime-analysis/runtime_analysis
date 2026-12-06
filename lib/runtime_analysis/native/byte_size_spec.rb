# frozen_string_literal: true

module RuntimeAnalysis
  module Native
    RSpec.describe ByteSize do
      describe ".parse" do
        it "passes an Integer through as a byte count" do
          expect(described_class.parse(1024)).to eq 1024
        end

        it "keeps every digit of an Integer too large for a Float to hold" do
          expect(described_class.parse((2**60) + 1)).to eq((2**60) + 1)
        end

        it "reads a number that is not an Integer as bytes, rounded down" do
          expect(described_class.parse(1536.7)).to eql 1536
        end

        it "treats nil and false as unbounded" do
          expect(described_class.parse(nil)).to be_nil
          expect(described_class.parse(false)).to be_nil
        end

        it "parses a bare number as bytes" do
          expect(described_class.parse("2048")).to eq 2048
        end

        it "parses 1024-based units, case-insensitively, with or without a B" do
          expect(described_class.parse("1K")).to eq 1024
          expect(described_class.parse("1kb")).to eq 1024
          expect(described_class.parse("250MB")).to eq 250 * 1024 * 1024
          expect(described_class.parse("1G")).to eq 1024**3
          expect(described_class.parse("1TB")).to eq 1024**4
        end

        it "allows a decimal and surrounding whitespace" do
          expect(described_class.parse(" 1.5G ")).to eq (1.5 * 1024**3).to_i
        end

        it "counts whole bytes" do
          expect(described_class.parse("1.5k")).to eql 1536
        end

        it "rejects nonsense" do
          expect { described_class.parse("banana") }.to raise_error(ArgumentError, 'invalid byte size: "banana"')
          expect { described_class.parse("10 PB") }.to raise_error(ArgumentError)
        end
      end
    end
  end
end
