# frozen_string_literal: true

require "runtime_analysis/query/surfaces/crystallise/rbs_notation"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Crystallise
        RSpec.describe RbsNotation do
          def rbs(type) = described_class.of(type)

          it "writes one class by its name" do
            expect(rbs(["School::Lesson"])).to eq "School::Lesson"
          end

          it "writes a value that was sometimes nil" do
            expect(rbs(%w[String nil])).to eq "String?"
          end

          it "writes several classes as a union, in brackets when it may be nil too" do
            expect(rbs(%w[String Symbol])).to eq "String | Symbol"
            expect(rbs(%w[String Symbol nil])).to eq "(String | Symbol)?"
          end

          it "writes true and false as bool, and nil alone as nil" do
            expect([rbs(["bool"]), rbs(["nil"])]).to eq %w[bool nil]
          end

          it "writes what an Array, a Set or a Range holds" do
            expect(rbs([["Array", %w[String nil]]])).to eq "Array[String?]"
            expect(rbs([["Set", ["Symbol"]]])).to eq "Set[Symbol]"
            expect(rbs([["Range", ["Integer"]]])).to eq "Range[Integer]"
          end

          it "writes a Hash with its keys and its values" do
            expect(rbs([["Hash", ["Symbol"], %w[String Integer]]])).to eq "Hash[Symbol, String | Integer]"
          end

          it "writes untyped for what a class holds when that is not known" do
            expect([rbs(["Array"]), rbs(["Hash"])]).to eq ["Array[untyped]", "Hash[untyped, untyped]"]
            expect(rbs([["Hash", ["Symbol"], nil]])).to eq "Hash[Symbol, untyped]"
          end

          it "writes any other class by its name alone, whatever it is said to hold" do
            expect(rbs([["Enumerator", ["String"]]])).to eq "Enumerator"
          end

          it "writes a class that is itself the value" do
            expect(rbs([["Class", ["School::Lesson"]], "nil"])).to eq "singleton(School::Lesson)?"
          end

          it "writes Class when it is not known which class, or it was one of several" do
            expect(rbs(["Class"])).to eq "Class"
            expect(rbs([["Class", %w[School::Lesson School::Badge]]])).to eq "Class"
          end

          it "writes untyped for a type that is not known at all" do
            expect([rbs(nil), rbs([]), described_class.untyped]).to eq %w[untyped untyped untyped]
          end
        end
      end
    end
  end
end
