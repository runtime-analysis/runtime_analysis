# frozen_string_literal: true

require "runtime_analysis/query/index/signatures/layers"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        RSpec.describe Layers do
          it "keeps a class only one table has" do
            beneath = { "String" => { "methods" => { "upcase" => 1 } } }
            over = { "Lesson" => { "methods" => { "title" => 2 } } }

            expect(described_class.merged(beneath, over)).to eq beneath.merge(over)
          end

          it "lays a class's methods over the ones beneath, name by name" do
            beneath = { "Lesson" => { "methods" => { "title" => 1, "pages" => 2 } } }
            over = { "Lesson" => { "methods" => { "pages" => 3 }, "class_methods" => { "find" => 4 } } }

            expect(described_class.merged(beneath, over))
              .to eq("Lesson" => { "methods" => { "title" => 1, "pages" => 3 }, "class_methods" => { "find" => 4 } })
          end

          it "lists the modules of both, the upper table's first and each once" do
            below = { "ancestors" => %w[Kernel Comparable], "extends" => ["Finders"] }
            above = { "ancestors" => %w[Titled Comparable] }

            expect(described_class.entry(below, above)).to eq("ancestors" => %w[Titled Comparable Kernel],
                                                              "extends" => ["Finders"])
            expect(described_class.entry(above, below)).to eq("ancestors" => %w[Kernel Comparable Titled],
                                                              "extends" => ["Finders"])
          end

          it "takes the upper table's superclass, and keeps the lower one where the upper names none" do
            expect(described_class.entry({ "superclass" => "Object", "methods" => { "title" => 1 } },
                                         { "superclass" => "Record" }))
              .to eq("superclass" => "Record", "methods" => { "title" => 1 })
            expect(described_class.entry({ "superclass" => "Record" }, { "methods" => {} }))
              .to eq("superclass" => "Record", "methods" => {})
          end
        end
      end
    end
  end
end
