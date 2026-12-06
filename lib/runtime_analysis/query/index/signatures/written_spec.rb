# frozen_string_literal: true

require "runtime_analysis/query/index/signatures/written"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        RSpec.describe Written do
          let(:known) { %w[School School::Lesson School::Grading School::Grading::Mark Lesson Teacher] }

          def settled(name, nesting) = described_class.settled(described_class.within(name, nesting), known)

          it "finds a name in the innermost namespace that has such a class, as Ruby looks" do
            expect(settled("Mark", "School::Grading")).to eq "School::Grading::Mark"
            expect(settled("Lesson", "School::Grading")).to eq "School::Lesson"
            expect(settled("Teacher", "School::Grading")).to eq "Teacher"
          end

          it "finds a name written with a namespace of its own" do
            expect(settled("Grading::Mark", "School::Lesson")).to eq "School::Grading::Mark"
          end

          it "leaves a name no class is known for as it was written" do
            expect(settled("Badge", "School::Grading")).to eq "Badge"
          end

          it "takes a name written outside every class, or rooted with ::, as the whole name" do
            expect(described_class.within("Lesson", nil)).to eq "Lesson"
            expect(described_class.within("::Lesson", nil)).to eq "Lesson"
            expect(settled("::Lesson", "School")).to eq "Lesson"
          end

          it "settles every name in a table, inside Arrays and Hashes, and leaves the keys and the rest alone" do
            lesson = described_class.within("Lesson", "School")
            table = { lesson => { "methods" => { "title" => [[0, 0, 0, nil, [["Array", [lesson, "nil"]]]]] } } }

            expect(described_class.resolved(table, known))
              .to eq(lesson => { "methods" => { "title" => [[0, 0, 0, nil, [["Array", ["School::Lesson", "nil"]]]]] } })
          end
        end
      end
    end
  end
end
