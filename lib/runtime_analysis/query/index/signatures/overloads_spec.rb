# frozen_string_literal: true

require "runtime_analysis/query/index/signatures/overloads"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        RSpec.describe Overloads do
          let(:overloads) do
            [[0, 0, 0, nil, ["None"]], [0, 1, 1, nil, ["One"]], [0, 2, 4, nil, ["Some"]], [0, 5, -1, nil, ["Many"]],
             [1, 0, 0, nil, ["Block"]]]
          end

          def chosen(**call) = described_class.chosen(overloads, **call)

          it "answers from the overload that takes the number of arguments passed" do
            expect((0..4).flat_map { |count| chosen(arguments: count) }).to eq %w[None One Some Some Some]
          end

          it "lets an overload with no upper limit take any number from its fewest up" do
            expect([5, 9].map { |count| chosen(arguments: count) }).to eq [["Many"], ["Many"]]
          end

          it "answers from every overload of the right kind when the number of arguments is not known" do
            expect(chosen).to eq %w[None One Some Many]
            expect(chosen(block: true)).to eq ["Block"]
          end

          it "answers from every overload when none fits the call" do
            expect(chosen(arguments: 1, block: true)).to eq %w[None One Some Many Block]
          end

          it "prefers the overload written for the first argument's class, when the call says what it is" do
            typed = [[0, 1, 1, "Float", ["Float"]], [0, 1, 1, nil, ["Integer"]], [0, 1, 1, "Rational", ["Rational"]]]

            expect(described_class.chosen(typed, arguments: 1, first: "Float")).to eq ["Float"]
            expect(described_class.chosen(typed, arguments: 1, first: "Complex")).to eq %w[Float Integer Rational]
            expect(described_class.chosen(typed, arguments: 1)).to eq %w[Float Integer Rational]
          end

          it "names a class once that several overloads return" do
            twice = [[0, 0, 0, nil, %w[String nil]], [0, 1, 1, nil, ["String"]]]

            expect(described_class.chosen(twice)).to eq %w[String nil]
          end
        end
      end
    end
  end
end
