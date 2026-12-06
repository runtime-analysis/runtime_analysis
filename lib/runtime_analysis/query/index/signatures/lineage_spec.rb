# frozen_string_literal: true

require "runtime_analysis/query/index/signatures/lineage"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        RSpec.describe Lineage do
          subject(:lineage) { described_class.new(classes) }

          let(:classes) do
            { "Lesson" => { "superclass" => "Record", "ancestors" => %w[Titled Dated], "extends" => ["Finders"] },
              "Record" => { "superclass" => "Object", "ancestors" => ["Dated"], "extends" => ["Scopes"] },
              "Titled" => { "ancestors" => ["Named"] },
              "Finders" => { "ancestors" => ["Queries"] } }
          end

          it "walks a class to its modules, then its superclass, then what every object has, each once" do
            expect(lineage.of("Lesson")).to eq %w[Lesson Titled Named Dated Record Object Kernel BasicObject]
          end

          it "gives a class it knows nothing of what every object has" do
            expect(lineage.of("Unknown")).to eq %w[Unknown Object Kernel BasicObject]
          end

          it "stops where modules include each other" do
            looped = described_class.new("A" => { "ancestors" => ["B"] }, "B" => { "ancestors" => %w[A C] })

            expect(looped.of("A")).to eq %w[A B C Object Kernel BasicObject]
          end

          it "climbs the superclasses of a class, itself first" do
            expect(lineage.superclasses("Lesson")).to eq %w[Lesson Record Object]
            expect(lineage.superclasses("Unknown")).to eq ["Unknown"]
          end

          it "stops where superclasses name each other" do
            looped = described_class.new("A" => { "superclass" => "B" }, "B" => { "superclass" => "A" })

            expect(looped.superclasses("A")).to eq %w[A B]
          end

          it "looks for a class method on each superclass and on the modules it extends, without Object's" do
            expect(lineage.of_class("Lesson"))
              .to eq [%w[Lesson class_methods], %w[Finders methods], %w[Queries methods],
                      %w[Record class_methods], %w[Scopes methods], %w[Object class_methods]]
          end

          it "looks for an instance method's parameters along the whole lineage" do
            expect(lineage.of_parameters("Titled", false))
              .to eq [%w[Titled params], %w[Named params], %w[Object params], %w[Kernel params], %w[BasicObject params]]
          end

          it "looks for a class method's parameters on the superclasses alone" do
            expect(lineage.of_parameters("Lesson", true))
              .to eq [%w[Lesson class_params], %w[Record class_params], %w[Object class_params]]
          end
        end
      end
    end
  end
end
