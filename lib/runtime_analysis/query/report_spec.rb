# frozen_string_literal: true

require "stringio"
require "runtime_analysis/query/report"

module RuntimeAnalysis
  module Query
    RSpec.describe Report do
      let(:document) do
        described_class.document(title: "Fx::Book#title", summary: "2 callers").tap do |doc|
          doc.finding(severity: :warning, message: "never called",
                      location: described_class.location(file: "app/fx.rb"),
                      related: [described_class.related(location: stub, message: "stubbed here")])
        end
      end
      let(:stub) { described_class.location(file: "spec/fx_spec.rb", line: 6) }
      let(:terminal) { Class.new(StringIO) { def tty? = true }.new }

      it "shows thirty rows unless asked for another number" do
        expect(described_class.top).to eq 30
      end

      it "starts a document with its title, and with no summary unless given one" do
        expect([document.title, document.summary, document.blocks.size]).to eq ["Fx::Book#title", "2 callers", 1]
        expect(described_class.document(title: "bare").summary).to be_nil
      end

      it "names a place by its file, and by its line when it has one" do
        expect([stub.to_s, described_class.location(file: "app/fx.rb").to_s]).to eq ["spec/fx_spec.rb:6", "app/fx.rb"]
      end

      it "ties a message to another place a finding is about" do
        expect(document.findings.first.related.map(&:to_h)).to eq [{ location: stub, message: "stubbed here" }]
      end

      it "writes a document as plain text unless it is given a paint" do
        expect(described_class.text(document)).to eq <<~TEXT
          Fx::Book#title
          · 2 callers
          ⚠ never called
            app/fx.rb
            \u21b3 stubbed here  spec/fx_spec.rb:6
        TEXT
      end

      it "writes a document in the colours of the paint it is given" do
        stub_const("ENV", {})

        expect(described_class.text(document, described_class.paint(terminal)))
          .to start_with "\e[1mFx::Book#title\e[0m\n"
      end

      it "does not paint what goes to a pipe or a file" do
        expect(described_class.paint(StringIO.new).call("ok", :red)).to eq "ok"
      end

      it "gives a document as a hash, and as the JSON of that hash" do
        expect(described_class.to_h(document)).to include(title: "Fx::Book#title", summary: "2 callers")
        expect(JSON.parse(described_class.json(document), symbolize_names: true).fetch(:blocks)).to eq [
          { type: "finding", severity: "warning", message: "never called", location: { file: "app/fx.rb", line: nil },
            detail: [], related: [{ file: "spec/fx_spec.rb", line: 6, message: "stubbed here" }] }
        ]
      end
    end
  end
end
