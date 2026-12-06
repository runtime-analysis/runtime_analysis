# frozen_string_literal: true

require "runtime_analysis/query/project"

module RuntimeAnalysis
  module Query
    class Project
      RSpec.describe Config do
        around { |example| Dir.mktmpdir { |root| (@root = root) && example.run } }

        def file = File.join(@root, ".ra.yml")

        def configured(source)
          File.write(file, source)
          described_class.load(@root)
        end

        it "is empty for a project with no .ra.yml" do
          expect(described_class.load(@root)).to have_attributes(boundaries: [], harness: [])
        end

        it "lists the boundaries a project names, quoted or not, without the comments" do
          config = configured(<<~YAML)
            # what reaches the outside
            boundaries:
              - Gateway.run   # the graph
              - "Billing::Client#post"
              - 'Ledger::*#write'
            \t- Till.ring\t# by tab

          YAML

          expect(config.boundaries).to eq ["Gateway.run", "Billing::Client#post", "Ledger::*#write", "Till.ring"]
        end

        it "takes a list written on one line" do
          expect(configured("boundaries: [Gateway.run, \"Billing::Client#post\" , ,'a, b']\n").boundaries)
            .to eq ["Gateway.run", "Billing::Client#post", "'a", "b'"]
          expect(configured("boundaries: []").boundaries).to eq []
        end

        it "lists the harness a project names beside its boundaries" do
          config = configured("harness:\n  - features/\n  - \"*_steps.rb\"\n  - Cucumber::World\n" \
                              "boundaries: [Gateway.run]\n")

          expect(config).to have_attributes(harness: ["features/", "*_steps.rb", "Cucumber::World"],
                                            boundaries: ["Gateway.run"])
        end

        it "adds to a list a key that is written twice" do
          expect(configured("boundaries: [A.a]\nharness:\n  - features/\nboundaries:\n  - B.b\n").boundaries)
            .to eq ["A.a", "B.b"]
        end

        it "passes over a key this build has no use for, and a key with nothing under it" do
          config = configured("later:\n  - something\nboundaries:\n  - Gateway.run\nempty:\n" \
                              "harness :\r\n  - features/ \r\n")

          expect(config).to have_attributes(boundaries: ["Gateway.run"], harness: ["features/"])
        end

        it "keeps a # that is inside quotes or inside a word, and a quote of the other kind" do
          config = configured("boundaries:\n  - \"Client#post\" # why\n  - Client#get\n  - 'say \"#hi\"' #x\n")

          expect(config.boundaries).to eq ["Client#post", "Client#get", "say \"#hi\""]
        end

        it "keeps a colon that is part of a name, and one that is quoted" do
          expect(configured("boundaries:\n  - Billing::Client#post\n  - \"a: b\"\n  - 'c:'\n").boundaries)
            .to eq ["Billing::Client#post", "a: b", "c:"]
        end

        {
          "boundaries:\n  - Gateway.run\n  nonsense\n" => ":3: expected `key:` or an indented `- item` under one",
          "- Gateway.run\n" => ":1: expected `key:` or an indented `- item` under one",
          "  - Gateway.run\n" => ":1: expected `key:` or an indented `- item` under one",
          ":\n  - Gateway.run\n" => ":2: expected `key:` or an indented `- item` under one",
          "boundaries:\n- Gateway.run\n" => ":2: expected `key:` or an indented `- item` under one",
          "boundaries:\n  x\nharness: [a]\n" => ":2: expected `key:` or an indented `- item` under one",
          "boundaries: [a\n" => ":1: expected a list: `- item` lines below the key, or [a, b] beside it",
          "boundaries: [a] b\n" => ":1: expected a list: `- item` lines below the key, or [a, b] beside it",
          "boundaries: x [a]\n" => ":1: expected a list: `- item` lines below the key, or [a, b] beside it",
          "boundaries: [a:]\n" => ":1: expected a string, not a mapping; quote it if the colon belongs to it",
          "boundaries:\n  -Gateway.run\n" => ":2: expected `key:` or an indented `- item` under one",
          "boundaries:\n  indented: [a]\n" => ":2: expected `key:` or an indented `- item` under one",
          "boundaries: Gateway.run\n" => ":1: expected a list: `- item` lines below the key, or [a, b] beside it",
          "boundaries: [Gateway.run\n" => ":1: expected a list: `- item` lines below the key, or [a, b] beside it",
          "boundaries: Gateway.run]\n" => ":1: expected a list: `- item` lines below the key, or [a, b] beside it",
          "boundaries:\n  - \"Gateway.run\n" => ":2: a quote is not closed",
          "boundaries:\n\n  - 'Gateway.run # x\n" => ":3: a quote is not closed",
          "boundaries:\n  - name: Gateway.run\n" =>
            ":2: expected a string, not a mapping; quote it if the colon belongs to it",
          "boundaries:\n  - name:\n" => ":2: expected a string, not a mapping; quote it if the colon belongs to it",
          "boundaries: [name: Gateway.run]\n" =>
            ":1: expected a string, not a mapping; quote it if the colon belongs to it"
        }.each do |source, wrong|
          it "refuses #{source.inspect}, naming the file and the line" do
            expect { configured(source) }.to raise_error(Project.unreadable_config, "#{file}#{wrong}")
          end
        end

        it "refuses with an error of its own, which is an ArgumentError" do
          expect(described_class.unreadable).to be < ArgumentError
          expect(described_class.unreadable).not_to eq ArgumentError
          expect(Project.unreadable_config).to eq described_class.unreadable
        end

        it "reads a list across lines that end in a carriage return, and blank lines between its items" do
          expect(configured("boundaries:\r\n  - A.a\r\n\r\n   \n  -   B.b  \r\n").boundaries).to eq ["A.a", "B.b"]
        end

        it "keeps the spaces inside a quoted item, and takes an empty quoted item" do
          expect(configured("boundaries:\n  - ' A.a '\n  - \"\"\nharness: [ ' x ' ]\n"))
            .to have_attributes(boundaries: [" A.a ", ""], harness: [" x "])
        end

        it "takes a key with spaces round its name and round its list" do
          expect(configured("  \nboundaries  :   [ A.a ]   \n").boundaries).to eq ["A.a"]
        end

        it "refuses a .ra.yml that cannot be read, naming it" do
          Dir.mkdir(file)

          expect { described_class.load(@root) }
            .to raise_error(Project.unreadable_config, /\A#{Regexp.escape(file)}: Is a directory/)
        end
      end
    end
  end
end
