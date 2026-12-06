# frozen_string_literal: true

require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        RSpec.describe Tree do
          def tree_with(entry_point)
            described_class.new("1-1").tap { |tree| tree.entry_point = entry_point }
          end

          describe "#spec?" do
            it "is true for an example under spec/" do
              expect(tree_with("spec/models/book_spec.rb:4")).to be_spec
            end

            it "is true for an example under test/" do
              expect(tree_with("./test/models/book_test.rb:4")).to be_spec
            end

            it "is true for an example co-located with the code it tests" do
              expect(tree_with("app/concepts/oracle/students/timetable_spec.rb:12")).to be_spec
              expect(tree_with("./lib/graph/config_test.rb:3")).to be_spec
            end

            it "is false for a request" do
              expect(tree_with("GET /books (BooksController#index)")).not_to be_spec
            end

            it "is false for a job" do
              expect(tree_with("RenewalJob#perform")).not_to be_spec
            end

            it "is false for a source file that is not an example" do
              expect(tree_with("app/concepts/oracle/students/timetable.rb:12")).not_to be_spec
            end

            it "is false for a tree nothing stamped" do
              expect(tree_with(nil).spec?).to be false
            end
          end

          describe "#run?" do
            it "is true for a request or a job" do
              expect(tree_with("GET /books (BooksController#index)").run?).to be true
            end

            it "is false for an example" do
              expect(tree_with("spec/models/book_spec.rb:4").run?).to be false
            end

            it "is false for a tree nothing stamped" do
              expect(tree_with(nil).run?).to be false
            end
          end

          describe "#unknown?" do
            it "is true for a tree nothing stamped" do
              expect(tree_with(nil).unknown?).to be true
            end

            it "is false for an example and for a request" do
              expect(tree_with("spec/models/book_spec.rb:4").unknown?).to be false
              expect(tree_with("GET /books (BooksController#index)").unknown?).to be false
            end
          end

          describe "#mentions?" do
            def call_to(step, klass, class_method, name, parent: nil)
              Node.new(Reading.row(:call, step: step, callee: Reading.row(:frame, klass, class_method, name)), parent)
            end

            subject(:tree) do
              tree_with("spec/requests/books_spec.rb:9").tap do |tree|
                tree.inner_entry("POST /books (BooksController#create)")
                tree.add(call_to(1, "Shelf", false, "place"))
                tree.add(call_to(2, "Desk", true, "open"))
              end
            end

            it "is true for part of the entry point" do
              expect(tree.mentions?("books_spec")).to be true
            end

            it "is true for part of a request that ran inside the tree" do
              expect(tree.mentions?("BooksController")).to be true
            end

            it "is true for part of a method at any root" do
              expect(tree.mentions?("Shelf#pl")).to be true
              expect(tree.mentions?("Desk.open")).to be true
            end

            it "is false for anything else, and for a method below a root" do
              tree.add(call_to(3, "Till", false, "ring", parent: tree.roots.first))

              expect(tree.mentions?("Till")).to be false
              expect(tree.mentions?("nope")).to be false
            end

            it "reads a tree nothing stamped by its roots alone" do
              expect(tree_with(nil).mentions?("")).to be true
              expect(tree_with(nil).mentions?("spec")).to be false
            end
          end

          describe "#pid" do
            it "is the process the tree's name starts with" do
              expect(described_class.new("4021-17").pid).to eq 4021
            end

            it "is 0 when the stream named no process" do
              expect(described_class.new("-17").pid).to eq 0
            end
          end

          it "is one call deep before any call is added" do
            expect(described_class.new("1-1").depth).to eq 1
          end
        end
      end
    end
  end
end
