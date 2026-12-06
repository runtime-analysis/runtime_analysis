# frozen_string_literal: true

require "runtime_analysis/query"
require "support/synthetic_graph"

module RuntimeAnalysis
  module Query
    RSpec.describe Tools, mutant_expression: %w[RuntimeAnalysis::Query::Tools RuntimeAnalysis::Query::Tools::Base*] do
      it "finds the five tools this gem carries" do
        expect(described_class.all.map(&:tool_name)).to contain_exactly(
          "verify_mock", "what_calls", "what_it_receives", "who_actually_answered", "where_nil_comes_from"
        )
      end

      it "refuses a name no tool has" do
        expect { described_class.find("what_calls_it") }.to raise_error(ArgumentError, 'unknown tool "what_calls_it"')
      end

      describe ".define" do
        subject(:tool) { described_class.define { argument :top, "How many chains" } }

        it "makes a tool of what the block declares, registered only once it names itself" do
          expect(tool.superclass).to equal described_class.find("what_calls").superclass
          expect(tool.arguments.map(&:name)).to eq [:top]
          expect(described_class.all).not_to include tool
        end
      end

      describe "a tool declaring itself" do
        let!(:tool) do
          described_class.define do
            tool "spec_only", "Made for this spec"
            argument :depth, "how far to look", type: :integer
            argument :method, "the method to ask about", required: true, positional: true
            argument :spec, "a spec file"
          end
        end

        after { described_class.registry.delete("spec_only") }

        it "is found by its name, and carries that and its description" do
          expect(described_class.find("spec_only")).to equal tool
          expect([tool.tool_name, tool.description]).to eq ["spec_only", "Made for this spec"]
        end

        it "takes its arguments as strings, optional and given by flag, unless it says otherwise" do
          expect(tool.arguments.map(&:to_h)).to eq [
            { name: :depth, type: :integer, required: false, description: "how far to look", positional: false },
            { name: :method, type: :string, required: true, description: "the method to ask about", positional: true },
            { name: :spec, type: :string, required: false, description: "a spec file", positional: false }
          ]
        end

        it "knows which of its arguments is given without a flag" do
          expect(tool.positional.name).to eq :method
        end

        it "reads the project in the working directory unless it is given one" do
          expect(tool.new(Index.synthetic.build(files: {})).project.root).to eq Dir.pwd
        end
      end
    end
  end
end
