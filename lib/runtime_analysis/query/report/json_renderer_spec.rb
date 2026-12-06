# frozen_string_literal: true

require "runtime_analysis/query/report"

module RuntimeAnalysis
  module Query
    module Report
      RSpec.describe JsonRenderer do
        let(:document) do
          Document.new(title: "Ledger#post", summary: "2 callers")
                  .text("plain").outline("Invoice#settle", "└ Ledger#post")
                  .table([{ name: "caller" }, { name: "calls" }], [["Invoice#settle", 3]]).list(%w[one two])
        end

        it "gives each kind of block its type and its contents" do
          expect(described_class.to_h(document)).to eq(
            title: "Ledger#post", summary: "2 callers",
            blocks: [{ type: "text", lines: ["plain"] }, { type: "text", lines: ["Invoice#settle", "└ Ledger#post"] },
                     { type: "table", columns: %w[caller calls], rows: [["Invoice#settle", 3]] },
                     { type: "list", items: %w[one two] }]
          )
        end

        it "leaves out what a finding does not have, and keeps the fix it has" do
          bare = Document.new(title: "t").finding(severity: :hint, message: "unused", fix: "delete it")

          expect(described_class.to_h(bare)[:blocks]).to eq [
            { type: "finding", severity: :hint, message: "unused", detail: [], fix: "delete it" }
          ]
        end

        it "writes the hash as indented JSON" do
          expect(described_class.render(Document.new(title: "t"))).to eq <<~JSON.chomp
            {
              "title": "t",
              "summary": null,
              "blocks": []
            }
          JSON
        end
      end
    end
  end
end
