# frozen_string_literal: true

require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        RSpec.describe Path do
          def path(id, parent, name)
            described_class.new(id, parent, Frame.new("K", false, name, "k.rb", id), "k.rb", 10 + id)
          end

          let(:root) { path(1, nil, "a") }
          let(:middle) { path(2, root, "b") }
          let(:leaf) { path(3, middle, "c") }

          it "lists every path above it, outermost first" do
            expect(leaf.lineage).to eq [root, middle]
          end

          it "has no lineage at a root" do
            expect(root.lineage).to eq []
          end

          it "does not let a caller alter the lineage it keeps" do
            expect { leaf.lineage << root }.to raise_error(FrozenError)
            expect { root.lineage << leaf }.to raise_error(FrozenError)
          end

          it "takes its container from the path above it" do
            expect(leaf.container("other.rb", 99)).to eq middle.callee
          end

          it "gives a root the (main) container at the call site it is asked about" do
            container = root.container("boot.rb", 7)

            expect(container.identity).to eq "(main)#(main)"
            expect(container.location).to eq "boot.rb:7"
          end

          it "reads as an unnamed root when the definition was lost" do
            expect(UNKNOWN_PATH.callee.identity).to eq "#"
            expect(UNKNOWN_PATH.lineage).to eq []
          end
        end
      end
    end
  end
end
