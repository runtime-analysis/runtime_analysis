# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"
require "tempfile"

module RuntimeAnalysis
  module RubyParsing
    RSpec.describe RubyParsing do
      def first_of(text) = described_class.tree_of(text).statements.body.first

      describe ".available?" do
        it "is true in a program that has loaded the parser" do
          expect(described_class.available?).to be_truthy
        end

        context "in a program that has not loaded the parser" do
          let(:installed) { [] }

          before do
            parser = Prism
            hide_const("Prism")
            allow(described_class).to receive(:require).with("prism") { stub_const("Prism", parser) && true }
            allow(Gem).to receive(:loaded_specs).and_return(Gem.loaded_specs.except("prism"))
            allow(Packages).to receive(:installed).with("prism").and_return(installed)
          end

          it "loads the one the program's bundle has chosen" do
            allow(Gem).to receive(:loaded_specs).and_return(Gem.loaded_specs.merge("prism" => :chosen))

            expect(described_class.available?).to be true
          end

          it "loads the only version installed, since no gem loaded later can ask for another" do
            installed << :only

            expect(described_class.available?).to be true
          end

          it "loads neither of two versions installed" do
            installed.push(:older, :newer)

            expect(described_class.available?).to be false
            expect(described_class).not_to have_received(:require)
          end

          it "has none to load when none is installed" do
            expect(described_class.available?).to be false
          end
        end
      end

      describe ".tree_of" do
        it "is the program a text holds" do
          expect(described_class.tree_of("plan\n").statements.body.map(&:name)).to eq [:plan]
        end

        it "counts lines from the one the text starts on" do
          expect(described_class.tree_of("plan", line: 7).statements.body.first.start_line).to eq 7
        end
      end

      describe ".tree_of_file" do
        it "is the program a file holds" do
          Tempfile.create(["plan", ".rb"]) do |file|
            file.write("plan\n")
            file.flush

            expect(described_class.tree_of_file(file.path).statements.body.map(&:name)).to eq [:plan]
          end
        end
      end

      describe ".errors_in" do
        it "is empty for Ruby that parses" do
          expect(described_class.errors_in("def plan = 1\n")).to eq []
        end

        it "holds what stops a text from parsing" do
          expect(described_class.errors_in("def plan(\n")).not_to be_empty
        end
      end

      describe ".visitor" do
        it "is the class a visitor of a tree inherits from" do
          seen = []
          visitor = Class.new(described_class.visitor) { define_method(:visit_call_node) { |node| seen << node.name } }
          described_class.tree_of("plan\nship\n").accept(visitor.new)

          expect(seen).to eq %i[plan ship]
        end
      end

      describe ".kind" do
        it "names what a node is" do
          expect(described_class.kind(first_of("plan"))).to eq :call_node
        end

        it "is nil where there is no node" do
          expect(described_class.kind(nil)).to be_nil
        end
      end

      describe ".kinds" do
        it "is the frozen list of the kinds named" do
          kinds = described_class.kinds(:call_node, :instance_variable_or_write_node)

          expect(kinds).to eq(%i[call_node instance_variable_or_write_node]).and be_frozen
        end

        it "refuses a kind the parser does not have" do
          expect { described_class.kinds(:call_node, :cal_node) }.to raise_error(ArgumentError, /cal_node/)
        end

        it "refuses a name of the parser's that is no kind of node" do
          expect { described_class.kinds(:node) }.to raise_error(ArgumentError, /node/)
          expect { described_class.kinds(:visitor) }.to raise_error(ArgumentError, /visitor/)
        end
      end

      describe ".by_kind" do
        it "is the frozen table it was given" do
          table = described_class.by_kind(string_node: "String", nil_node: "NilClass")

          expect(table).to eq(string_node: "String", nil_node: "NilClass").and be_frozen
        end

        it "refuses a table keyed by a kind the parser does not have" do
          expect { described_class.by_kind(strin_node: "String") }.to raise_error(ArgumentError, /strin_node/)
        end
      end

      describe "what a node is" do
        {
          call?: "plan.ship", definition?: "def plan; end", symbol?: ":plan", array?: "[plan]", self?: "self",
          nil_literal?: "nil", constant?: "Plan"
        }.each do |predicate, text|
          it "answers #{predicate} for #{text}" do
            expect(described_class.public_send(predicate, first_of(text))).to be true
            expect(described_class.public_send(predicate, first_of("1"))).to be false
            expect(described_class.public_send(predicate, nil)).to be false
          end
        end

        it "takes a path of constants for a constant" do
          expect(described_class.constant?(first_of("Plan::Step"))).to be true
        end

        it "tells a block from a block passed by name" do
          expect(described_class.block?(first_of("plan { ship }").block)).to be true
          expect(described_class.block?(first_of("plan(&ship)").block)).to be false
          expect(described_class.block?(nil)).to be false
        end

        it "tells a body of statements from an empty one" do
          expect(described_class.statements?(first_of("def plan; ship; end").body)).to be true
          expect(described_class.statements?(first_of("def plan; end").body)).to be false
        end

        it "tells keywords passed to a call from a hash, and knows their pairs" do
          keywords = first_of("plan(by: 1)").arguments.arguments.first

          expect(described_class.keyword_hash?(keywords)).to be true
          expect(described_class.keyword_hash?(first_of("{ by: 1 }"))).to be false
          expect(described_class.pair?(keywords.elements.first)).to be true
          expect(described_class.pair?(first_of("plan(**by)").arguments.arguments.first.elements.first)).to be false
        end
      end

      describe ".bare_call?" do
        it "is a call of one of the names with no receiver" do
          expect(described_class.bare_call?(first_of("include Plan"), %i[include extend])).to be true
        end

        it "is not a call on a receiver, a call of another name, or anything but a call" do
          expect(described_class.bare_call?(first_of("plan.include Plan"), [:include])).to be false
          expect(described_class.bare_call?(first_of("prepend Plan"), [:include])).to be false
          expect(described_class.bare_call?(first_of("Plan"), [:include])).to be false
        end
      end

      describe ".full_name" do
        it "is a constant's name as written" do
          expect(described_class.full_name(first_of("Plan"))).to eq "Plan"
          expect(described_class.full_name(first_of("::Plan::Step"))).to eq "::Plan::Step"
        end

        it "is nil for what is no constant" do
          expect(described_class.full_name(first_of("plan"))).to be_nil
          expect(described_class.full_name(nil)).to be_nil
        end

        it "is nil for a path with a part only running the program can name" do
          expect(described_class.full_name(first_of("plan::Step"))).to be_nil
        end

        it "is nil for a path with a part left unwritten" do
          expect(described_class.full_name(first_of("Plan::"))).to be_nil
        end
      end

      describe ".specification" do
        it "describes a gem by name and version, and hands it over to be filled in" do
          described = described_class.specification("shelf", "1.4.2") { |gem| gem.summary = "books" }

          expect([described.full_name, described.summary]).to eq ["shelf-1.4.2", "books"]
        end
      end

      describe ".specification_at" do
        it "reads the description of a gem from its gemspec" do
          Tempfile.create(["shelf", ".gemspec"]) do |file|
            file.write(described_class.specification("shelf", "1.4.2") { |gem| gem.files = ["lib/shelf.rb"] }.to_ruby)
            file.flush

            expect(described_class.specification_at(file.path).files).to eq ["lib/shelf.rb"]
          end
        end
      end
    end
  end
end
