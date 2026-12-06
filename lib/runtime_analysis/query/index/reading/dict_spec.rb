# frozen_string_literal: true

require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        RSpec.describe Dict do
          subject(:dict) { described_class.new(pid: 4021) }

          let(:callee) { Frame.new("K", false, "a", "k.rb", 1) }

          it "resolves a string by the id it was defined under" do
            dict.define(3, "K")

            expect(dict.resolve(3)).to eq "K"
          end

          it "reads an id it never saw as an empty label" do
            expect(dict.resolve(3)).to eq ""
          end

          it "names a tree by the stream's pid and the number a native row carries" do
            expect(dict.tree(17)).to eq "4021-17"
          end

          it "keeps the whole name the Ruby sink wrote for a tree" do
            expect(dict.tree("99-17")).to eq "99-17"
          end

          it "hangs a path on the path of its caller" do
            dict.define_path(1, nil, callee, "k.rb", 4)
            dict.define_path(2, 1, callee, "k.rb", 9)

            expect(dict.path(2)).to have_attributes(id: 2, parent: dict.path(1), callee: callee, call_file: "k.rb",
                                                    call_line: 9)
            expect(dict.path(1).parent).to be_nil
          end

          it "takes a later definition of a path over the first" do
            dict.define_path(1, nil, callee, "k.rb", 4)
            dict.define_path(1, nil, callee, "other.rb", 5)

            expect(dict.path(1).call_file).to eq "other.rb"
          end

          it "reads a path it never saw as one with no name and no ancestors" do
            expect(dict.path(8)).to be(UNKNOWN_PATH)
          end

          it "keeps a line, and reads a missing or negative one as none" do
            expect([0, 12, -1, nil].map { |line| dict.resolve_line(line) }).to eq [0, 12, nil, nil]
          end
        end
      end
    end
  end
end
