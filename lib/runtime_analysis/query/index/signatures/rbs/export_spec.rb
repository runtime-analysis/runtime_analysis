# frozen_string_literal: true

require "runtime_analysis/query/index/signatures/rbs/export"
require "tmpdir"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Rbs
          RSpec.describe Export, mutant_expression: %w[RuntimeAnalysis::Query::Index::Signatures::Rbs::Export*
                                                       RuntimeAnalysis::Query::Index::Signatures::Rbs::Types*] do
            let(:shipped) do
              <<~RBS
                class BasicObject
                end

                class Object < BasicObject
                end

                class Module
                end

                class Class < Module
                  def new: () -> untyped
                end

                class Integer
                end

                module Shouting
                  def shout: () -> Text
                end

                module Finders
                  def find: (Integer) -> instance
                end

                type label = Text | Integer

                class Registry
                  def self.lookup: (Integer) -> Text
                end

                class Text
                  include Shouting
                  extend Finders

                  def self.parse: (Text) -> Text?
                  def initialize: (Integer) -> void
                  def upcase: () -> Text
                  def label: () -> label
                  def pad: (Integer) -> Text
                         | (Integer, ?fill: Text) -> Text
                  def each: () { (Text) -> void } -> self
                          | () -> untyped
                end

                class Broken < Missing
                  def size: () -> Integer
                end
              RBS
            end

            subject(:export) { described_class.new(environment) }

            let(:environment) do
              Dir.mktmpdir do |dir|
                File.write(File.join(dir, "shipped.rbs"), shipped)
                loader = Library.loader(core_root: nil)
                loader.add(path: Pathname(dir))
                Library.environment(loader)
              end
            end

            it "has what each of a class's own methods returns, on its instances and on the class" do
              expect(export.to_h.fetch("Text")).to include(
                "methods" => include("upcase" => [[0, 0, 0, nil, ["Text"]]]),
                "class_methods" => { "parse" => [[0, 1, 1, "Text", %w[Text nil]]] }
              )
            end

            it "has a class's superclass, the modules it extends and everything it inherits" do
              expect(export.to_h.fetch("Text")).to include(
                "superclass" => "Object", "extends" => ["Finders"], "ancestors" => %w[Shouting Object BasicObject]
              )
              expect(export.to_h.fetch("Shouting").keys).to contain_exactly("ancestors", "methods", "class_methods")
            end

            it "reads a type alias as what it stands for" do
              expect(export.to_h.fetch("Text")["methods"]).to include("label" => [[0, 0, 0, nil, %w[Integer Text]]])
            end

            it "has overloads that come to the same thing once" do
              expect(export.to_h.fetch("Text")["methods"]).to include("pad" => [[0, 1, 1, "Integer", ["Text"]]])
            end

            it "has a class whose only methods are the class's own" do
              expect(export.to_h.fetch("Registry")).to include(
                "methods" => {}, "class_methods" => { "lookup" => [[0, 1, 1, "Integer", ["Text"]]] }
              )
            end

            it "leaves out a method one of whose overloads has no result, and new" do
              expect(export.to_h.fetch("Text")["methods"]).not_to include("each")
              expect(export.to_h.fetch("Text")["class_methods"]).not_to include("new")
            end

            it "leaves out a class with no method of its own" do
              expect(export.to_h.keys).to eq %w[Finders Registry Shouting Text]
            end

            it "says which classes rbs could not build" do
              export.to_h

              expect(export.skipped).to eq ["::Broken: RBS::NoSuperclassFoundError"]
            end
          end
        end
      end
    end
  end
end
