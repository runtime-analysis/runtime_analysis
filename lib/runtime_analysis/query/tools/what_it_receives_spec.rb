# frozen_string_literal: true

require "runtime_analysis/query"
require "support/synthetic_graph"
require "support/written_project"

module RuntimeAnalysis
  module Query
    module Tools
      RSpec.describe WhatItReceives, mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::WhatItReceives*
        RuntimeAnalysis::Query::Tools::Base*
      ] do
        let(:graph) { Index.load(RecordedFixture.dir) }

        subject(:tool) { described_class.new(graph, project: Project.new(File.dirname(RecordedFixture.dir))) }

        it "describes each positional argument's classes and the messages it received" do
          text = Report.text(tool.call(method: "Fx::Report#summary_line"))

          expect(text)
            .to include("6 calls \u00b7 1 call site", "arg 1", "classes   Fx::Book", "receives  #title #weeks")
          expect(text).to include("from 0 spec examples and 6 app runs")
        end

        it "answers for the method asked about, without the per-caller breakdown unless asked for it" do
          doc = tool.call(method: "Fx::Report#summary_line")

          expect(doc.title).to eq "Fx::Report#summary_line"
          expect(Report.text(doc)).not_to include("by caller")
        end

        it "gives each argument's details as key and value pairs to whoever reads the answer as data" do
          details = Report.to_h(tool.call(method: "Fx::Report#summary_line"))[:blocks][1]

          expect(details).to eq(type: "table", columns: %w[k v],
                                rows: [["  classes", "Fx::Book"], ["  receives", "#title #weeks"],
                                       ["  never", "#unlocked? #unlock!"]])
        end

        it "lists the public methods of the argument's class that were never sent" do
          text = Report.text(tool.call(method: "Fx::Report#summary_line"))
          expect(text).to match(/never\s+#unlocked\? #unlock!/)
        end

        it "describes each keyword argument once, by name, however many calls passed it" do
          text = Report.text(tool.call(method: "Fx::Book#initialize"))

          expect(text).to include("classes   Integer")
          expect(text.lines.map(&:strip).grep(/\A\w+:\z/)).to eq %w[weeks: unlocked:]
        end

        it "breaks classes down per caller with --by-caller, under a heading" do
          answer = Report.to_h(tool.call(method: "Fx::Report#summary_line", by_caller: true))

          expect(answer[:blocks].last(2)).to eq [
            { type: "text", lines: ["by caller"] },
            { type: "table", columns: %w[caller argument classes calls],
              rows: [["(main)#(main)", "book (arg 1)", "Fx::Book", 6]] }
          ]
        end
      end

      RSpec.describe WhatItReceives, "for arguments the fixture has no room for", mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::WhatItReceives*
        RuntimeAnalysis::Query::Tools::Base*
      ] do
        let(:money) { %w[cents currency round negate zero? abs format split].map { |name| "  def #{name} = 1\n" }.join }
        let(:ledger) do
          "  def post(amount) = amount\n  define_method(:void) { |entry| entry }\n" \
            "  def share(amount, parts = 2, *others, memo: nil) = amount\n"
        end
        let(:root) do
          WrittenProject.root("app/models/money.rb" => "class Money\n#{money}end\n",
                              "app/models/voucher.rb" => "class Voucher\n  def self.issue = 1\n  def redeem = 1\nend\n",
                              "app/models/ledger.rb" => "class Ledger\n#{ledger}end\n")
        end
        let(:graph) do
          Index.synthetic.build(root: root, files: {}, calls: [
                                  { from: "Invoice#settle", to: "Ledger#post", count: 2, args: %w[Money] },
                                  { from: "Gift#apply", to: "Ledger#void", args: %w[Voucher] },
                                  { from: "Refund#process", to: "Ledger#void", count: 2, args: %w[Money] },
                                  { from: "Gift#apply", to: "Ledger#share", args: %w[Money] },
                                  { from: "Gift#apply", to: "Ledger#share", args: %w[Money Integer Voucher] },
                                  { from: "Gift#apply", to: "Ledger#share", args: %w[Money Integer] },
                                  { from: "Refund#process", to: "Ledger#reverse", count: 2, args: %w[Money] },
                                  { from: "Refund#process", to: "Ledger#reverse", args: %w[RSpec::Mocks::Double],
                                    spec: true }
                                ])
        end
        let(:six_and_more) { "never     #cents #currency #round #negate #zero? #abs \u2026 2 more" }

        subject(:tool) { described_class.new(graph, project: Project.new(root)) }

        def answer(method) = Report.text(tool.call(method: method)).lines.map(&:strip)

        it "names an argument as the source does, and by position alone when the source has no def for it" do
          expect(answer("Ledger#post")).to include("amount (arg 1)")
          expect(answer("Ledger#void")).to include("arg 1")
        end

        it "names the arguments the method declares one by one, required or optional, and no others" do
          expect(answer("Ledger#share").grep(/arg \d/)).to eq ["amount (arg 1)", "parts (arg 2)", "arg 3"]
        end

        def by_caller(method) = tool.call(method: method, by_caller: true).blocks.last.rows

        it "counts the calls and the distinct places they were made from" do
          expect(tool.call(method: "Ledger#void").summary).to eq "3 calls \u00b7 2 call sites"
        end

        it "says so when the app sent an argument no messages" do
          expect(answer("Ledger#post")).to include("receives  (no app messages)")
        end

        it "shows the first six methods never sent and counts the rest" do
          expect(answer("Ledger#post")).to include(six_and_more)
        end

        it "lists a short set of unsent instance methods in full, and nothing for a class the source does not define" do
          expect(answer("Ledger#share").grep(/\Anever/)).to eq [six_and_more, "never     #redeem"]
        end

        it "does not take a double seen in a spec for a second class of the argument" do
          expect(answer("Ledger#reverse")).to include("classes   Money 2 \u00b7 RSpec::Mocks::Double 1", six_and_more)
        end

        it "puts the caller that called most first" do
          expect(by_caller("Ledger#void"))
            .to eq [["Refund#process", "arg 1", "Money", 2], ["Gift#apply", "arg 1", "Voucher", 1]]
        end

        it "gives a caller a row for each argument it passed, counting the calls that passed it" do
          expect(by_caller("Ledger#share")).to eq [["Gift#apply", "amount (arg 1)", "Money", 3],
                                                   ["Gift#apply", "parts (arg 2)", "Integer", 2],
                                                   ["Gift#apply", "arg 3", "Voucher", 1]]
        end

        it "lists the call sites under each class of a mixed argument, as a table of its own" do
          expect(Report.to_h(tool.call(method: "Ledger#void"))[:blocks][2])
            .to eq(type: "table", columns: ["class", "call site", "calls"],
                   rows: [["  Voucher", "app/models/gift.rb:1", 1], ["  Money", "app/models/refund.rb:1", 2]])
        end

        it "lists no call sites for an argument that was always one class" do
          expect(Report.to_h(tool.call(method: "Ledger#post"))[:blocks].map { |block| block[:type] })
            .to eq %w[text table text]
        end

        it "counts each class when an argument was given more than one, and names no unsent methods for a mix" do
          lines = answer("Ledger#void")

          expect(lines).to include("classes   Money 2 \u00b7 Voucher 1")
          expect(lines.grep(/\Anever/)).to be_empty
        end
      end

      RSpec.describe WhatItReceives, "for an argument given more than one class", mutant_expression: %w[
        RuntimeAnalysis::Query::Tools::WhatItReceives*
        RuntimeAnalysis::Query::Tools::Base*
      ] do
        let(:root) do
          WrittenProject.root("app/models/order.rb" => "class Order\n  def add(item, count = 1) = item\nend\n")
        end
        let(:graph) { Index.synthetic.build(root: root, files: {}, calls: calls) }

        subject(:tool) { described_class.new(graph, project: Project.new(root)) }

        def sent(line, classes, from: "Shop#open", **)
          { from: from, to: "Order#add", site: "bin/shop", line: line, args: classes, ** }
        end

        def tables(**)
          tool.call(method: "Order#add", **).blocks.select { |block| block.respond_to?(:rows) }.map(&:rows)
        end

        context "when one call passed nothing and a class came from two sites" do
          let(:calls) do
            [sent(1, %w[Item Integer]), sent(2, %w[Item]), sent(3, %w[Item String]),
             sent(4, %w[Item Integer], count: 2)]
          end

          it "puts the rarest class first, then a class's busiest site, and skips the call that passed nothing" do
            expect(tables[2]).to eq [["  String", "bin/shop:3", 1], ["  Integer", "bin/shop:4", 2],
                                     ["  Integer", "bin/shop:1", 1]]
          end
        end

        context "when two classes were seen as often as each other" do
          let(:calls) { [sent(9, %w[Symbol]), sent(5, %w[String]), sent(7, %w[Symbol]), sent(6, %w[String])] }

          it "puts them in order of name, and their sites as first met" do
            expect(tables[1]).to eq [["  String", "bin/shop:5", 1], ["  String", "bin/shop:6", 1],
                                     ["  Symbol", "bin/shop:9", 1], ["  Symbol", "bin/shop:7", 1]]
          end
        end

        context "when nine call sites or callers are level with each other" do
          let(:level) { (1..9).map { |line| sent(line, %w[String], from: "Shop#open#{10 - line}") } }
          let(:calls) { [sent(10, %w[Symbol], count: 10), *level] }

          it "keeps the sites in the order they were met" do
            expect(tables[1].map { |row| row[1] }).to eq((1..10).map { |line| "bin/shop:#{line}" })
          end

          it "keeps the callers in the order they were met" do
            graph = Index.synthetic.build(root: root, files: {}, calls: level)
            tool = described_class.new(graph, project: Project.new(root))

            expect(tool.call(method: "Order#add", by_caller: true).blocks.last.rows.map(&:first))
              .to eq((1..9).map { |line| "Shop#open#{10 - line}" })
          end
        end

        context "when a keyword was given two classes, by callers that called as often as each other" do
          let(:calls) do
            [sent(3, %w[Item], count: 2, kwargs: { at: ["Float", 1] }),
             sent(4, %w[Item Symbol], from: "Till#ring", count: 2,
                                      kwargs: { at: ["String", 2], source: ["String", 3] })]
          end

          it "lists the call sites under each class of the keyword" do
            expect(tables[3]).to eq [["  Float", "bin/shop:3", 2], ["  String", "bin/shop:4", 2]]
          end

          it "keeps each position and keyword apart by caller, in the order the callers were met" do
            expect(tables(by_caller: true).last).to eq [
              ["Shop#open", "item (arg 1)", "Item", 2], ["Shop#open", "at:", "Float", 2],
              ["Till#ring", "item (arg 1)", "Item", 2], ["Till#ring", "count (arg 2)", "Symbol", 2],
              ["Till#ring", "at:", "String", 2], ["Till#ring", "source:", "String", 2]
            ]
          end
        end
      end
    end
  end
end
