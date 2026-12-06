# frozen_string_literal: true

require "runtime_analysis/recording/format"

module RuntimeAnalysis
  module Recording
    module Format
      RSpec.describe Format do
        it "reads the format it knows, and any before it" do
          expect(described_class.check(VERSION)).to be_nil
          expect(described_class.check(VERSION - 1)).to be_nil
        end

        it "refuses a newer format, naming both" do
          newer = VERSION + 1

          expect { described_class.check(newer) }
            .to raise_error(Newer, /format #{newer}.*reads up to format #{VERSION}/)
        end

        it "answers with its opcode, version and the error a newer format raises" do
          answers = [described_class.opcode, described_class.version, described_class.newer]

          expect(answers).to eq [OPCODE, VERSION, Newer]
        end

        it "numbers what a row means apart from how a segment is laid out: 3 since a class with no name is named " \
           "after the app's code" do
          expect([described_class.meaning, MEANING, VERSION]).to eq [3, 3, 1]
        end

        it "heads a stream with its opcode then its version" do
          expect(described_class.header).to eq [9, VERSION]
        end
      end
    end
  end
end
