# frozen_string_literal: true

require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        RSpec.describe Values do
          subject(:values) { described_class.new }

          it "holds no print of a call the probe wrote nothing for" do
            expect(values).to have_attributes(receiver: [false, 0], args: [], kwargs: [], return: nil)
          end

          it "keeps the print of the receiver and of what came back" do
            values.set(0, 0, [false, 812])
            values.set(3, 0, [true, 44])

            expect(values).to have_attributes(receiver: [false, 812], return: [true, 44], args: [], kwargs: [])
          end

          it "keeps each argument at its position, with no print for one the probe skipped" do
            values.set(1, 2, [true, 7])
            values.set(1, 0, [false, 9])

            expect(values.args).to eq [[false, 9], [false, 0], [true, 7]]
          end

          it "keeps the first sixteen arguments and no more" do
            values.set(1, 15, [true, 1])
            values.set(1, 16, [true, 2])
            values.set(1, -1, [true, 3])

            expect(values.args).to eq [*([[false, 0]] * 15), [true, 1]]
          end

          it "keeps each keyword by name, in the order written" do
            values.set(2, "weeks", [true, 5])
            values.set(2, "author", [false, 6])

            expect(values.kwargs).to eq [["weeks", [true, 5]], ["author", [false, 6]]]
          end

          it "passes over a role it does not know" do
            values.set(4, 0, [true, 5])

            expect(values).to have_attributes(receiver: [false, 0], args: [], kwargs: [], return: nil)
          end
        end
      end
    end
  end
end
