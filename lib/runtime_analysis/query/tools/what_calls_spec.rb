# frozen_string_literal: true

require "runtime_analysis/query"
require "support/receiver_named_graph"
require "support/written_project"

module RuntimeAnalysis
  module Query
    module Tools
      RSpec.describe WhatCalls, mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::WhatCalls*
        RuntimeAnalysis::Query::Tools::Base*
      ] do
        let(:graph) { Index.load(RecordedFixture.dir) }
        let(:project) { Project.new(File.dirname(RecordedFixture.dir)) }

        subject(:tool) { described_class.new(graph, project: project) }

        it "registers itself with its arguments" do
          expect(Tools.find("what_calls")).to eq described_class
          expect(described_class.positional.name).to eq :method
        end

        it "lists callers with call site, count and the number of recorded runs" do
          doc = tool.call(method: "Fx::Curriculum#unlocked_for")

          expect(doc.title).to eq "Fx::Curriculum#unlocked_for"
          expect(doc.summary).to eq "1 caller in 1 recorded run"
          table = doc.blocks.first
          expect(table.rows).to eq [["Fx::Enrollment#unlock_next", "app/fx.rb:35", 4, ""]]
        end

        it "names each column for whoever reads the answer as data" do
          answer = Report.to_h(tool.call(method: "Fx::Curriculum#unlocked_for"))
          expect(answer[:blocks].first[:columns]).to eq %w[caller site calls note]
        end

        it "names a spec file as the caller of a call made from its body" do
          rows = tool.call(method: "Fx::Curriculum#archived_books").blocks.first.rows
          expect(rows.first[0]).to end_with("spec/support/recorded_fixture.rb")
        end

        it "accepts a bare method name when it is unambiguous" do
          expect(tool.call(method: "unlocked_for").title).to eq "Fx::Curriculum#unlocked_for"
        end

        it "explains an unknown or ambiguous name" do
          expect { tool.call(method: "nope") }.to raise_error(UnknownMethod, /no recorded method/)
          expect { tool.call(method: "initialize") }.to raise_error(UnknownMethod, /ambiguous/)
        end
      end

      RSpec.describe WhatCalls, "noting how each caller reached the method", mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::WhatCalls*
        RuntimeAnalysis::Query::Tools::Base*
        RuntimeAnalysis::Query::Tools::MethodLookup*
      ] do
        let(:root) do
          WrittenProject.root(
            "app/billing/v2_payment_gateway.rb" => "class Billing::V2PaymentGateway\n  def charge = 1\nend\n",
            "app/models/invoice.rb" => "class Invoice\n  def settle = gateway.public_send(:charge)\nend\n",
            "app/models/refund.rb" => "class Refund\n  def process = gateway.charge\nend\n",
            "spec/models/refund_spec.rb" => "RSpec.describe Refund do\n  it { gateway.__send__(:charge) }\nend\n"
          )
        end
        let(:graph) do
          Index.synthetic.build(
            root: root, files: { "Billing::V2PaymentGateway" => "app/billing/v2_payment_gateway.rb" },
            calls: [{ from: "Invoice#settle", to: "Billing::V2PaymentGateway#charge", count: 4, line: 2 },
                    { from: "Refund#process", to: "Billing::V2PaymentGateway#charge", count: 3, line: 2 }],
            chains: [{ path: ["Billing::V2PaymentGateway#charge"], count: 2, spec: true, line: 7,
                       site: "spec/billing/v2_payment_gateway_spec.rb" },
                     { path: ["Billing::V2PaymentGateway#charge"], spec: true, line: 9,
                       site: "spec/models/invoice_spec.rb" },
                     { path: ["Billing::V2PaymentGateway#charge"], spec: true, line: 2,
                       site: "spec/models/refund_spec.rb" },
                     { path: ["Billing::V2PaymentGateway#charge"], line: 3, site: "bin/settle_all.rb" }]
          )
        end
        let(:answer) do
          described_class.new(graph, project: Project.new(root)).call(method: "Billing::V2PaymentGateway#charge")
        end

        subject(:rows) { answer.blocks.first.rows }

        it "counts the recorded runs the callers were seen in" do
          expect(answer.summary).to eq "6 callers in 2 recorded runs"
        end

        it "says which dynamic dispatch a call went through, read off the calling line" do
          expect(rows).to include(["Invoice#settle", "app/models/invoice.rb:2", 4, "via public_send"],
                                  ["Refund#process", "app/models/refund.rb:2", 3, ""])
        end

        it "tells the method's own spec, named after its class, from another spec that calls it" do
          expect(rows).to include(
            ["spec/billing/v2_payment_gateway_spec.rb", "spec/billing/v2_payment_gateway_spec.rb:7", 2, "its own spec"],
            ["spec/models/invoice_spec.rb", "spec/models/invoice_spec.rb:9", 1, "spec"]
          )
        end

        it "gives both notes for a spec that calls through a dynamic dispatch" do
          expect(rows)
            .to include(["spec/models/refund_spec.rb", "spec/models/refund_spec.rb:2", 1, "via __send__ \u00b7 spec"])
        end

        it "leaves a call from a script that is not a spec without a note" do
          expect(rows).to include(["bin/settle_all.rb", "bin/settle_all.rb:3", 1, ""])
        end
      end

      RSpec.describe WhatCalls, "asked by the name in the source", mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::WhatCalls*
        RuntimeAnalysis::Query::Tools::Base*
        RuntimeAnalysis::Query::Tools::MethodLookup*
      ] do
        let(:root) { WrittenProject.root("app/models/room.rb" => "class Room\n\n  def receive = 1\nend\n") }

        subject(:tool) { described_class.new(Index.receiver_named.recorded(root: root), project: Project.new(root)) }

        it "lists the callers of every class that received the method" do
          doc = tool.call(method: "Room#receive")

          expect(doc.title).to eq "Room#receive"
          expect(doc.blocks.first.rows.map { |row| row.first(3) })
            .to eq [["Webhook#reply", "app/models/webhook.rb:1", 3], ["Message#deliver", "app/models/message.rb:1", 2]]
        end
      end
    end
  end
end
