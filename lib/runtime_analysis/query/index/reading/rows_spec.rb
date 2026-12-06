# frozen_string_literal: true

require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        module Rows
          RSpec.describe Rows do
            let(:dict) { Dict.new(pid: 7) }

            before do
              { 4 => "Widget", 6 => "widget.rb", 8 => "spin", 9 => "Integer", 10 => "label", 11 => "String",
                12 => "helper", 15 => "ArgumentError", 1 => "spec/widget_spec.rb:3", 5 => "build",
                20 => "Book" }.each { |id, string| dict.define(id, string) }
            end

            it "reads past the mark of a format it knows, and refuses a newer one" do
              opcode, version = Recording.format_header

              expect(described_class.decode([opcode, version], dict)).to be_nil
              expect { described_class.decode([opcode, version + 1], dict) }
                .to raise_error(/reads up to format #{version}/)
            end

            it "decodes an ANSWERED row into the name a method_missing was asked for" do
              answered = described_class.decode([8, "31292-2", 2, 8], dict)

              expect(answered.to_h).to eq(uuid: "31292-2", step: 2, name: "spin")
            end

            it "decodes an INNER_ENTRY row into the request that ran inside the tree, as it was written" do
              dict.define(40, "./POST /books")

              expect(described_class.decode([11, 2, 40], dict).to_h).to eq(uuid: "7-2", identity: "./POST /books")
              expect(described_class.decode([11, "9-4", 40], dict).uuid).to eq "9-4"
            end

            it "decodes a VALUE row into the print of one value of a call" do
              expect(described_class.decode([12, 2, 5, 1, 3, 1, 9041], dict).to_h)
                .to eq(uuid: "7-2", step: 5, role: 1, key: 3, print: [true, 9041])
              expect(described_class.decode([12, "9-4", 5, 0, 0, 0, 812], dict).to_h)
                .to eq(uuid: "9-4", step: 5, role: 0, key: 0, print: [false, 812])
            end

            it "names a keyword's VALUE row by the keyword" do
              expect(described_class.decode([12, 2, 5, 2, 10, 2, 77], dict).to_h)
                .to eq(uuid: "7-2", step: 5, role: 2, key: "label", print: [false, 77])
            end

            it "passes over a VALUE row cut short" do
              expect(described_class.decode([12, 2, 5, 1, 3, 1], dict)).to be_nil
            end

            it "names the tree of every kind of row by the stream's pid when the row carries only its number" do
              rows = [[8, 2, 2, 8], [5, 2, 1], [2, 2, 2, 9, 13], [3, 2, 1, 2, 0], [4, 2, 1, 15]]

              expect(rows.map { |row| described_class.decode(row, dict).uuid }).to eq ["7-2"] * 5
            end

            it "consumes a DICT row into the dict and yields nothing" do
              expect(described_class.decode([0, 99, "Thing"], dict)).to be_nil
              expect(dict.resolve(99)).to eq "Thing"
            end

            it "decodes a tier-3 RECORD with call site, container, callee and the identity tail" do
              row = [1, "31292-2", 2, 6, 2, 4, false, 8, 6, 2, 4, false, 12, 6, 3, 3, 1, 648, 9, 7]
              call = described_class.decode(row, dict)

              expect(call.uuid).to eq "31292-2"
              expect(call.step).to eq 2
              expect(call.call_file).to eq "widget.rb"
              expect(call.call_line).to eq 2
              expect(call.container.identity).to eq "Widget#spin"
              expect(call.callee.identity).to eq "Widget#helper"
              expect(call.callee.location).to eq "widget.rb:3"
              expect(call.tier).to eq 3
              expect(call.argc).to eq 1
              expect(call.receiver_oid).to eq 648
              expect(call.args).to eq [Arg.new("Integer", 7)]
            end

            it "names a tree by the stream's pid when the row carries only the tree's number" do
              dict = Dict.new(pid: 31_292)
              call = described_class.decode([1, 2, 1, 6, 9, 4, true, 5, 6, 4, 4, false, 12, 6, 3], dict)

              expect(call.uuid).to eq "31292-2"
            end

            it "decodes a tier-1 RECORD with no tail and a class method flag" do
              call = described_class.decode([1, "1-1", 1, 6, 9, 4, true, 5, 6, 4, 4, false, 12, 6, 3], dict)

              expect(call.container.identity).to eq "Widget.build"
              expect(call.tier).to eq 1
              expect(call.args).to eq []
              expect(call.receiver_oid).to be_nil
            end

            it "decodes a tier-2 tail as argument classes without identities" do
              call = described_class.decode([1, "1-1", 1, 6, 9, 4, false, 5, 6, 4, 4, false, 12, 6, 3, 2, 2, 9, 11],
                                            dict)

              expect(call.tier).to eq 2
              expect(call.argc).to eq 2
              expect(call.args.map(&:klass)).to eq %w[Integer String]
            end

            it "treats a -1 or null line as unknown and an unknown id as an empty label" do
              call = described_class.decode([1, "1-1", 1, 6, -1, 4, false, 5, 6, -1, 4, false, 12, 6, nil], dict)

              expect(call.call_line).to be_nil
              expect(call.container.line).to be_nil
              expect(call.callee.line).to be_nil
              expect(call.callee.location).to eq "widget.rb"
              expect(described_class.decode([5, "1-1", 404], dict).identity).to eq ""
            end

            describe "path rows" do
              before do
                described_class.decode([6, 1, 0, 4, false, 8, 6, 2, 6, 40], dict)
                described_class.decode([6, 2, 1, 20, true, 5, 6, 9, 6, 3], dict)
              end

              it "consumes a PATH row into the dict and yields nothing" do
                expect(described_class.decode([6, 3, 2, 4, false, 12, 6, 3, 6, 10], dict)).to be_nil
                expect(dict.path(3).callee.identity).to eq "Widget#helper"
                expect(dict.path(3)).to have_attributes(call_file: "widget.rb", call_line: 10)
              end

              it "treats a -1 line as unknown in a PATH row and at a CALL's site" do
                described_class.decode([6, 3, 2, 4, false, 12, 6, -1, 6, -1], dict)
                call = described_class.decode([7, 5, 3, 3, 6, -1], dict)

                expect([dict.path(3).call_line, call.callee.line, call.call_line]).to eq [nil, nil, nil]
              end

              it "decodes a CALL through its path: callee from the path, container from the path's parent" do
                call = described_class.decode([7, 5, 2, 2, 6, 3], Dict.new(pid: 77).tap { |d| copy_into(d) })

                expect(call).to have_attributes(uuid: "77-5", step: 2, call_file: "widget.rb", call_line: 3, tier: 1)
                expect(call.callee.identity).to eq "Book.build"
                expect(call.container.identity).to eq "Widget#spin"
              end

              it "gives a root call the (main) container at the row's own call site" do
                call = described_class.decode([7, 5, 1, 1, 6, 41], dict)

                expect(call.container).to be_main
                expect(call.container.location).to eq "widget.rb:41"
              end

              it "names every ancestor, outermost first" do
                described_class.decode([6, 3, 2, 4, false, 12, 6, 3, 6, 10], dict)
                call = described_class.decode([7, 5, 3, 3, 6, 10], dict)

                expect(call.path.lineage.map { |path| path.callee.identity }).to eq %w[Widget#spin Book.build]
              end

              it "decodes the tier tail that follows the call site" do
                call = described_class.decode([7, 5, 2, 2, 6, 3, 3, 1, 648, 9, 7], dict)

                expect(call).to have_attributes(tier: 3, argc: 1, receiver_oid: 648, args: [Arg.new("Integer", 7)])
              end

              it "reads a CALL whose path was never defined as an unnamed root" do
                call = described_class.decode([7, 5, 2, 404, 6, 3], dict)

                expect(call.callee.identity).to eq "#"
                expect(call.path.lineage).to eq []
              end

              def copy_into(other)
                strings = { 4 => "Widget", 6 => "widget.rb", 8 => "spin", 5 => "build", 20 => "Book" }
                strings.each { |id, string| other.define(id, string) }
                described_class.decode([6, 1, 0, 4, false, 8, 6, 2, 6, 40], other)
                described_class.decode([6, 2, 1, 20, true, 5, 6, 9, 6, 3], other)
              end
            end

            it "decodes RETURN, including an optional element tail" do
              plain = described_class.decode([2, "31292-2", 2, 9, 13], dict)
              expect(plain).to have_attributes(uuid: "31292-2", step: 2, klass: "Integer", oid: 13, elements: [])

              with_elements = described_class.decode([2, "1-1", 1, 9, 13, 2, 20, 100, 20, 101], dict)
              expect(with_elements.elements).to eq [Arg.new("Book", 100), Arg.new("Book", 101)]
            end

            it "decodes KWARGS at tier 2 (name, class) and tier 3 (name, class, oid)" do
              tier2 = described_class.decode([3, "1-1", 5, 2, 2, 10, 11, 8, 9], dict)
              expect(tier2.to_h).to eq(uuid: "1-1", step: 5, tier: 2, kw_argc: 2,
                                       kwargs: [Kwarg.new("label", "String"), Kwarg.new("spin", "Integer")])

              tier3 = described_class.decode([3, "31292-2", 1, 3, 2, 10, 11, 656, 8, 9, 657], dict)
              expect(tier3.kwargs).to eq [Kwarg.new("label", "String", 656), Kwarg.new("spin", "Integer", 657)]
            end

            it "reads the identity of each keyword at any tier from 3 up" do
              kwargs = described_class.decode([3, "1-1", 1, 4, 1, 10, 11, 656], dict)

              expect(kwargs.kwargs).to eq [Kwarg.new("label", "String", 656)]
            end

            it "ignores an opcode it does not know" do
              expect(described_class.decode([99, "1-1", 1], dict)).to be_nil
            end

            it "decodes an UNWIND with where it was raised, and the message and receiver of a NoMethodError" do
              dict.define(0, "lib/zero.rb")
              unwind = described_class.decode([4, "1-3", 6, 15, 0, 12, 8, 4], dict)

              expect(unwind.to_h).to eq(uuid: "1-3", step: 6, klass: "ArgumentError", file: "lib/zero.rb", line: 12,
                                        missing: "spin", receiver: "Widget")
            end

            it "leaves out of an UNWIND what the row marks as unknown or stops short of" do
              marked = described_class.decode([4, "1-3", 6, 15, -1, 0, -1, -1], dict)
              negative = described_class.decode([4, "1-3", 6, 15, 6, -1], dict)
              short = described_class.decode([4, "1-3", 6, 15], dict)

              expect([marked, short].map { |unwind| unwind.to_h.values_at(:file, :line, :missing, :receiver) })
                .to eq [[nil, nil, nil, nil]] * 2
              expect(negative.to_h).to include(file: "widget.rb", line: nil)
            end

            it "decodes UNWIND and ENTRY" do
              expect(described_class.decode([4, "31292-3", 1, 15],
                                            dict)).to have_attributes(step: 1, klass: "ArgumentError")
              expect(described_class.decode([5, "31292-1", 1],
                                            dict)).to have_attributes(identity: "spec/widget_spec.rb:3")
              dict.define(2, "./spec/other_spec.rb:9")
              expect(described_class.decode([5, "31292-1", 2], dict).identity).to eq "spec/other_spec.rb:9"
            end
          end
        end
      end
    end
  end
end
