# frozen_string_literal: true

require "runtime_analysis/query/surfaces/crystallise/lexical"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        RSpec.describe Lexical do
          let(:known) { %w[School School::Lesson School::Grading School::Grading::Mark School::Grading::String Teacher] }

          def from(*nesting) = described_class.new(nesting, known)

          it "drops the namespace a class shares with where it is written" do
            expect(from("School::Grading::Mark", "School::Grading", "School").name("School::Lesson")).to eq "Lesson"
            expect(from("School::Lesson", "School").name("School::Grading::Mark")).to eq "Grading::Mark"
          end

          it "drops the longest namespace it shares, wherever in the nesting that is" do
            expect(from("School::Grading", "School").name("School::Grading::Mark")).to eq "Mark"
            expect(from("School", "School::Grading").name("School::Grading::Mark")).to eq "Mark"
          end

          it "names a class by its own last part from inside it" do
            expect(from("School::Lesson", "School").name("School::Lesson")).to eq "Lesson"
          end

          it "keeps the whole name where Ruby would not look in the namespace" do
            expect(from("School::Grading::Mark").name("School::Lesson")).to eq "School::Lesson"
            expect(from.name("School::Lesson")).to eq "School::Lesson"
          end

          it "roots a name that a nearer class of the same name would hide" do
            expect(from("School::Grading::Mark", "School::Grading", "School").name("String")).to eq "::String"
            expect(from("School::Lesson", "School").name("String")).to eq "String"
          end

          it "roots a namespaced name whose first part a nearer namespace would answer" do
            expect(from("School::Lesson", "School").name("Grading::Scale")).to eq "::Grading::Scale"
          end

          it "leaves bool, nil and the like alone" do
            expect(from("School").name("bool")).to eq "bool"
          end

          it "renames every class in a type, inside an Array or a Hash too" do
            type = [["Array", ["School::Lesson", "nil"]], ["Hash", ["Symbol"], ["School::Grading::Mark"]], "Teacher",
                    ["School::Roster", ["School::Lesson"]]]

            renamed = [["Array", %w[Lesson nil]], ["Hash", ["Symbol"], ["Grading::Mark"]], "Teacher",
                       ["Roster", ["Lesson"]]]

            expect(from("School::Lesson", "School").type(type)).to eq renamed
            expect(from("School").type(nil)).to be_nil
          end
        end
      end
    end
  end
end
