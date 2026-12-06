# frozen_string_literal: true

require "runtime_analysis/query"
require "runtime_analysis/query/surfaces/crystallise/seen"
require "runtime_analysis/query/surfaces/crystallise/sorbet_notation"
require "runtime_analysis/query/surfaces/crystallise/rbs_notation"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        RSpec.describe "a type written out",
                       mutant_expression: %w[RuntimeAnalysis::Query::Surfaces::Crystallise::SorbetNotation*
                                             RuntimeAnalysis::Query::Surfaces::Crystallise::Notation*] do
          def sorbet(type) = SorbetNotation.of(type)
          def rbs(type) = RbsNotation.of(type)

          it "writes one class by its name" do
            expect([sorbet(["School::Lesson"]), rbs(["School::Lesson"])]).to eq ["School::Lesson", "School::Lesson"]
          end

          it "writes a value that was sometimes nil" do
            expect([sorbet(%w[String nil]), rbs(%w[String nil])]).to eq ["T.nilable(String)", "String?"]
          end

          it "writes several classes as a union" do
            expect(sorbet(%w[String Symbol])).to eq "T.any(String, Symbol)"
            expect(rbs(%w[String Symbol])).to eq "String | Symbol"
            expect(sorbet(%w[String Symbol nil])).to eq "T.nilable(T.any(String, Symbol))"
            expect(rbs(%w[String Symbol nil])).to eq "(String | Symbol)?"
          end

          it "writes true and false as a boolean, and nil alone as nil" do
            expect([sorbet(["bool"]), rbs(["bool"])]).to eq ["T::Boolean", "bool"]
            expect([sorbet(["nil"]), rbs(["nil"])]).to eq %w[NilClass nil]
          end

          it "writes what an Array or a Hash holds, and untyped for what is not known" do
            expect(sorbet([["Array", ["String"]]])).to eq "T::Array[String]"
            expect(rbs([["Array", %w[String nil]]])).to eq "Array[String?]"
            expect(sorbet(["Array"])).to eq "T::Array[T.untyped]"
            expect(rbs(["Hash"])).to eq "Hash[untyped, untyped]"
            expect(sorbet([["Hash", ["Symbol"], nil]])).to eq "T::Hash[Symbol, T.untyped]"
          end

          it "writes a class that is itself the value" do
            expect(sorbet([["Class", ["School::Lesson"]]])).to eq "T.class_of(School::Lesson)"
            expect(rbs([["Class", ["School::Lesson"]], "nil"])).to eq "singleton(School::Lesson)?"
            expect([sorbet(["Class"]), rbs(["Class"])]).to eq ["T::Class[T.anything]", "Class"]
          end

          it "writes only Class where the value is not said to be one plain class" do
            holding = [["Class", [["Array", ["String"]]]]]

            expect([sorbet(holding), rbs(holding)]).to eq ["T::Class[T.anything]", "Class"]
            expect(sorbet([["Class", %w[School::Lesson School::Badge]]])).to eq "T::Class[T.anything]"
          end

          it "writes untyped for a type that is not known at all" do
            expect([sorbet(nil), rbs(nil)]).to eq ["T.untyped", "untyped"]
            expect([sorbet([]), rbs([])]).to eq ["T.untyped", "untyped"]
          end
        end

        RSpec.describe Seen do
          def shape(classes, elements: nil)
            Index.shape(classes: classes, messages: {}, senders: {}, spec_calls: 1, run_calls: 0,
                        elements: elements)
          end

          it "names the classes a value was seen as, the one seen most first" do
            expect(described_class.type(shape({ "Symbol" => 1, "String" => 4 }))).to eq %w[String Symbol]
          end

          it "names classes seen equally often in the order of their names" do
            expect(described_class.type(shape({ "Symbol" => 2, "String" => 2 }))).to eq %w[String Symbol]
          end

          it "names nil last however often it was seen" do
            expect(described_class.type(shape({ "NilClass" => 5, "String" => 1 }))).to eq %w[String nil]
          end

          it "names nil, true and false the way a signature does" do
            seen = shape({ "String" => 2, "NilClass" => 1, "TrueClass" => 1, "FalseClass" => 3 })

            expect(described_class.type(seen)).to eq %w[bool String nil]
          end

          it "says what an Array held" do
            expect(described_class.type(shape({ "Array" => 2 }, elements: shape({ "Vx::Lesson" => 4 }))))
              .to eq [["Array", ["Vx::Lesson"]]]
          end

          it "says a class that was itself the value is that class, and not one of its instances" do
            seen = shape({ "#<Class:Vx::Lesson>" => 2, "#<Class:Vx::Badge>" => 1, "NilClass" => 1 })

            expect(described_class.type(seen)).to eq [["Class", ["Vx::Lesson"]], ["Class", ["Vx::Badge"]], "nil"]
            expect(described_class.type(shape({ "#<Class:(anonymous)>" => 1 }))).to be_nil
          end

          it "leaves a spec's double out when a real class was seen too" do
            expect(described_class.type(shape({ "RSpec::Mocks::InstanceVerifyingDouble" => 3, "Vx::Lesson" => 1 })))
              .to eq ["Vx::Lesson"]
          end

          it "knows nothing of a value a double stood in for, when the signature is enforced as the code runs" do
            seen = shape({ "RSpec::Mocks::InstanceVerifyingDouble" => 3, "Vx::Lesson" => 1 })
            holding = shape({ "Array" => 1 }, elements: seen)

            expect(described_class.type(seen, enforced: true)).to be_nil
            expect(Seen.enforced.type(seen)).to be_nil
            expect(described_class.type(holding, enforced: true)).to eq ["Array"]
            expect(described_class.type(shape({ "Vx::Lesson" => 1 }), enforced: true)).to eq ["Vx::Lesson"]
          end

          it "names the public class of a relation Rails keeps private, when the signature is enforced" do
            relation = shape({ "Authoring::Book::ActiveRecord_Relation" => 2, "Array" => 1 })
            proxy = shape({ "Lesson::ActiveRecord_Associations_CollectionProxy" => 1,
                            "Book::ActiveRecord_Associations_CollectionProxy" => 1 })

            expect(described_class.type(relation, enforced: true)).to eq %w[ActiveRecord::Relation Array]
            expect(Seen.enforced.type(relation)).to eq %w[ActiveRecord::Relation Array]
            expect(described_class.type(proxy, enforced: true)).to eq ["ActiveRecord::Associations::CollectionProxy"]
            expect(described_class.type(relation)).to eq %w[Authoring::Book::ActiveRecord_Relation Array]
          end

          it "knows nothing of a value seen only as a double, as a class with no name, or not at all" do
            expect(described_class.type(shape({ "RSpec::Mocks::Double" => 3 }))).to be_nil
            expect(described_class.type(shape({ "#<Class:0x000000012>" => 1, "String" => 1 }))).to be_nil
            expect(described_class.type(shape({}))).to be_nil
          end
        end
      end
    end
  end
end
