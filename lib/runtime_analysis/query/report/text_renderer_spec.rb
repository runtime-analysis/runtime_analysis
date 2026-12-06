# frozen_string_literal: true

require "runtime_analysis/query/report"
require "runtime_analysis/query/report/paint"

module RuntimeAnalysis
  module Query
    module Report
      RSpec.describe TextRenderer do
        let(:document) do
          Document.new(title: "Fx::Book#title", summary: "2 callers").tap do |doc|
            rows = [["Fx::Shelf#list", 1200], ["Fx::Cart#add", 3]]
            doc.table([{ name: "caller" }, { name: "calls" }], rows, header: true)
            doc.finding(severity: :error, message: "stub is a false positive",
                        location: Location.new(file: "spec/a_spec.rb", line: 4), detail: ["your stub returns nil"],
                        fix: "return a Book",
                        related: [Related.new(location: Location.new(file: "app/a.rb", line: 9), message: "was nil")])
            doc.finding(severity: :warning, message: "nil began here")
            doc.finding(severity: :info, message: "never ran")
            doc.text("· 1 of 2 rows shown.", "a plain line")
          end
        end

        let(:plain) do
          <<~TEXT
            Fx::Book#title
            · 2 callers
              caller          calls
              Fx::Shelf#list  1,200
              Fx::Cart#add        3
            ✗ stub is a false positive
              spec/a_spec.rb:4
              your stub returns nil
              ↳ was nil  app/a.rb:9
              → return a Book
            ⚠ nil began here
            · never ran
            · 1 of 2 rows shown.
            a plain line
          TEXT
        end

        def runs_table(header:, rows: [["Fx::Shelf#list", 1200, "hot path"], ["Fx::Cart#add", 3, nil]])
          columns = [{ name: "method" }, { name: "app runs" }, { name: "note" }]
          described_class.render(Document.new(title: "t").table(columns, rows, header: header))
        end

        def painted
          described_class.render(document, Paint.new(true))
        end

        it "renders plain text unless given paint" do
          expect(described_class.render(document)).to eq plain
        end

        it "says the same thing in colour, with every column still in line" do
          expect(Paint.strip(painted)).to eq plain
        end

        it "makes the title bold and the summary dim" do
          expect(painted).to start_with("\e[1mFx::Book#title\e[0m\n\e[2m· 2 callers\e[0m\n")
        end

        it "makes a table's header bold and leaves its rows alone" do
          expect(painted).to include("\e[1m  caller          calls\e[0m\n  Fx::Shelf#list  1,200\n")
        end

        it "marks a finding by how serious it is" do
          expect(painted).to include("\e[1;31m✗\e[0m stub is a false positive", "\e[33m⚠\e[0m nil began here",
                                     "\e[2m·\e[0m never ran")
        end

        it "picks out where a finding is, the trail to it, and the fix" do
          expect(painted).to include("  \e[36mspec/a_spec.rb:4\e[0m\n  your stub returns nil\n",
                                     "  \e[2m↳ was nil  app/a.rb:9\e[0m\n", "  \e[32m→ return a Book\e[0m\n")
        end

        it "prints the title alone when there is no summary, and a list one item to a line" do
          expect(described_class.render(Document.new(title: "t").list(%w[one two]))).to eq "t\n- one\n- two\n"
        end

        it "widens a column to fit its header, and ends no line with spaces" do
          expect(runs_table(header: true)).to eq <<~TEXT
            t
              method          app runs  note
              Fx::Shelf#list     1,200  hot path
              Fx::Cart#add           3
          TEXT
        end

        it "sizes columns by their cells alone when there is no header row" do
          expect(runs_table(header: false)).to eq <<~TEXT
            t
              Fx::Shelf#list  1,200  hot path
              Fx::Cart#add        3
          TEXT
        end

        it "prints a row that stops short of the last column" do
          expect(runs_table(header: false, rows: [["Fx::Shelf#list", 1200, "hot path"], ["Fx::Cart#add"]]))
            .to eq "t\n  Fx::Shelf#list  1,200  hot path\n  Fx::Cart#add\n"
        end

        it "dims a note about the rows left out, and leaves other text alone" do
          expect(painted).to end_with("\e[2m· 1 of 2 rows shown.\e[0m\na plain line\n")
        end
      end
    end
  end
end
