# frozen_string_literal: true

require "runtime_analysis/query/report"

module RuntimeAnalysis
  module Query
    module Report
      RSpec.describe Document do
        subject(:doc) { described_class.new(title: "Finance::Accounts#debit", summary: "4 callers in 3 recorded runs") }

        before do
          doc.table([{ name: "caller" }, { name: "site" }, { name: "calls" }],
                    [["Invoice#settle", "app/models/invoice.rb:41", 1204],
                     ["Refund#process", "app/services/refund.rb:22", 57]])
          doc.finding(severity: :error, message: "stub Curriculum#unlocked_for is a false positive",
                      location: Location.new(file: "spec/models/enrollment_spec.rb", line: 12),
                      detail: ["your stub returns [:geometry] Array<Symbol>"], fix: "return Books")
          doc.list(%w[one two])
          doc.text("plain", "lines")
        end

        it "renders aligned text with thousands separators and severity marks" do
          expect(TextRenderer.render(doc)).to eq <<~TEXT
            Finance::Accounts#debit
            \u00b7 4 callers in 3 recorded runs
              Invoice#settle  app/models/invoice.rb:41   1,204
              Refund#process  app/services/refund.rb:22     57
            \u2717 stub Curriculum#unlocked_for is a false positive
              spec/models/enrollment_spec.rb:12
              your stub returns [:geometry] Array<Symbol>
              \u2192 return Books
            - one
            - two
            plain
            lines
          TEXT
        end

        it "renders the same document as JSON, every block with its type and its parts" do
          expect(JSON.parse(JsonRenderer.render(doc), symbolize_names: true)).to eq(
            title: "Finance::Accounts#debit", summary: "4 callers in 3 recorded runs",
            blocks: [
              { type: "table", columns: %w[caller site calls],
                rows: [["Invoice#settle", "app/models/invoice.rb:41", 1204],
                       ["Refund#process", "app/services/refund.rb:22", 57]] },
              { type: "finding", severity: "error", message: "stub Curriculum#unlocked_for is a false positive",
                location: { file: "spec/models/enrollment_spec.rb", line: 12 },
                detail: ["your stub returns [:geometry] Array<Symbol>"], fix: "return Books" },
              { type: "list", items: %w[one two] },
              { type: "text", lines: %w[plain lines] }
            ]
          )
        end

        it "prints a header row when the table asks for one" do
          headed = described_class.new(title: "t")
          headed.table([{ name: "fan-in" }, { name: "method" }], [[14, "Finance::Accounts#debit"]], header: true)

          expect(TextRenderer.render(headed)).to eq "t\n  fan-in  method\n      14  Finance::Accounts#debit\n"
        end

        describe "#top" do
          it "keeps a document whole when its rows fit" do
            expect(doc.top(6)).to equal doc
            expect(doc.top(7)).to equal doc
          end

          it "keeps the first rows across blocks and says how many it left out" do
            cut = doc.top(4)

            expect(JsonRenderer.to_h(cut)[:blocks].map { |block| block[:type] }).to eq %w[table finding list text]
            expect(TextRenderer.render(cut))
              .to end_with("- one\n\u00b7 4 of 6 rows shown. Set top to a number or to all for more.\n")
            expect(cut.title).to eq doc.title
            expect(cut.summary).to eq doc.summary
          end

          it "cuts inside a table and drops what follows" do
            cut = doc.top(1)

            expect(cut.blocks.first.rows).to eq [["Invoice#settle", "app/models/invoice.rb:41", 1204]]
            expect(cut.blocks.size).to eq 2
          end

          it "leaves the document it was cut from as it was" do
            doc.top(1)

            expect(doc.blocks.first.rows.size).to eq 2
            expect(doc).to be_errors
          end

          it "reads a count given as text and shows everything for all" do
            expect(doc.top("1").blocks.first.rows.size).to eq 1
            expect(doc.top("all")).to equal doc
          end

          it "refuses a count that is not a number" do
            expect { doc.top("some") }.to raise_error(ArgumentError)
          end

          it "counts and cuts an outline line by line, and renders it as text" do
            tree = described_class.new(title: "t").outline("Invoice#settle", "\u2514 Ledger#post", "Refund#process")

            expect(tree.size).to eq 3
            expect(TextRenderer.render(tree.top(2)))
              .to start_with("t\nInvoice#settle\n\u2514 Ledger#post\n\u00b7 2 of 3")
            expect(JsonRenderer.to_h(tree)[:blocks].first).to eq(type: "text", lines: tree.blocks.first.lines)
          end

          it "shows 30 rows unless told otherwise" do
            long = described_class.new(title: "t").table([{ name: "n" }], (1..40).map { |n| [n] })

            expect(long.top.blocks.first.rows.size).to eq 30
          end
        end

        it "exposes findings and whether any is an error" do
          expect(doc.findings.size).to eq 1
          expect(doc).to be_errors
          expect(described_class.new(title: "x")).not_to be_errors
          expect(described_class.new(title: "x").finding(severity: :warning, message: "slow")).not_to be_errors
        end

        it "gives a finding no detail and no related places unless it is told some" do
          bare = described_class.new(title: "t").finding(severity: :info, message: "never ran")

          expect(bare.findings.first).to have_attributes(location: nil, detail: [], fix: nil, related: [])
        end

        it "takes the lines of a text or an outline one by one or as a list" do
          listed = described_class.new(title: "t").text(%w[one two]).outline(%w[a b])

          expect(listed.blocks.map(&:lines)).to eq [%w[one two], %w[a b]]
        end

        it "reads a location with no line as its file" do
          expect(Location.new(file: "app/models/invoice.rb").to_s).to eq "app/models/invoice.rb"
        end

        it "reads a location with no file as nothing" do
          expect(Location.new.to_s).to eq ""
        end

        it "keeps the header row of a table cut to its first rows" do
          headed = described_class.new(title: "t").table([{ name: "n" }], [[1], [2], [3]], header: true)

          expect(TextRenderer.render(headed.top(2))).to start_with "t\n  n\n  1\n  2\n"
        end

        it "serialises a finding with only the parts it has" do
          bare = described_class.new(title: "t").finding(severity: :info, message: "never ran")

          expect(JsonRenderer.to_h(bare)[:blocks])
            .to eq [{ type: "finding", severity: :info, message: "never ran", detail: [] }]
        end

        it "serialises the trail of places a finding is related to" do
          trail = [Related.new(location: Location.new(file: "app/a.rb", line: 9), message: "was nil")]
          traced = described_class.new(title: "t").finding(severity: :error, message: "crashed", related: trail)

          expect(JsonRenderer.to_h(traced)[:blocks].first[:related])
            .to eq [{ file: "app/a.rb", line: 9, message: "was nil" }]
        end

        it "rejects an unknown severity" do
          expect { doc.finding(severity: :fatal, message: "x") }
            .to raise_error(ArgumentError, "unknown severity :fatal")
        end
      end
    end
  end
end
