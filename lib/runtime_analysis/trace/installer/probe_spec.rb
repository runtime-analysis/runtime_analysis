# frozen_string_literal: true

require "runtime_analysis/trace/installer/probe"

module RuntimeAnalysis
  module Trace
    class Installer
      RSpec.describe Probe do
        let(:shop) do
          Class.new do
            def self.name = "Lies"
            def self.to_s = "Lies"
          end
        end

        before { stub_const("ProbedShop", shop) }

        it "covers an instance method named Klass#name" do
          expect(described_class.new(["ProbedShop#price"]).covers?(ProbedShop, :price, false)).to be(true)
        end

        it "covers a class method named Klass.name, wrapped on the singleton class" do
          expect(described_class.new(["ProbedShop.tax"]).covers?(ProbedShop.singleton_class, :tax, true)).to be(true)
        end

        it "tells an instance method from a class method of the same name" do
          probe = described_class.new(["ProbedShop.price"])

          expect(probe.covers?(ProbedShop, :price, false)).to be(false)
        end

        it "covers nothing it was not told of" do
          expect(described_class.new(["ProbedShop#price"]).covers?(ProbedShop, :tax, false)).to be(false)
        end

        it "covers nothing when there is no list" do
          expect(described_class.new(nil).covers?(ProbedShop, :price, false)).to be(false)
        end

        it "covers every method for *" do
          expect(described_class.new(["*"]).covers?(Class.new, :anything, false)).to be(true)
        end

        it "names a class by its own name, not one it gives itself" do
          expect(described_class.new(["Lies#price"]).covers?(ProbedShop, :price, false)).to be(false)
        end

        it "covers nothing of an anonymous class" do
          expect(described_class.new(["#price"]).covers?(Class.new, :price, false)).to be(false)
        end
      end
    end
  end
end
