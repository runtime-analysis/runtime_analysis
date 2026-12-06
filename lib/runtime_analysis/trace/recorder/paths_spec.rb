# frozen_string_literal: true

require "runtime_analysis/trace/recorder/paths"

module RuntimeAnalysis
  module Trace
    class Recorder
      RSpec.describe Paths do
        subject(:paths) { described_class.new }

        let(:location) { Struct.new(:path, :lineno).new("app/foo.rb", 12) }
        let(:outer) { ["Foo", :outer, "app/foo.rb", 1, false] }
        let(:inner) { ["Bar", :inner, "app/bar.rb", 2, true] }

        it "has no path for a hash it has not been given" do
          expect(paths[:unseen]).to be_nil
        end

        it "numbers paths from 1 in the order they are defined" do
          first = paths.define(:a, 0, outer, location)
          second = paths.define(:b, :a, inner, location)

          expect([first.id, second.id]).to eq [1, 2]
        end

        it "keeps the frame and the call site a path was first recorded at" do
          path = paths.define(:a, 0, outer, location)

          expect(path).to have_attributes(frame: outer, call_file: "app/foo.rb", call_line: 12)
        end

        it "counts the routes it holds" do
          paths.define(:a, 0, outer, location)
          paths.define(:b, :a, inner, location)
          paths.define(:a, 0, outer, location)

          expect(paths.size).to eq 2
        end

        it "links a path to the path of its caller, and a root to nothing" do
          root = paths.define(:a, 0, outer, location)
          child = paths.define(:b, :a, inner, location)

          expect(child.parent).to eq root
          expect(root.parent).to be_nil
          expect([child.frame, child.parent.frame]).to eq [inner, outer]
        end

        it "takes two routes for different ones, and nothing else for a route" do
          root = paths.define(:a, 0, outer, location)
          child = paths.define(:b, :a, inner, location)

          nothing = nil

          expect([root == child, root == root.id, root == nothing]).to eq [false, false, false]
        end

        it "prints a route as its number, and not as the table of every route" do
          expect(paths.define(:a, 0, outer, location).inspect)
            .to eq "#<RuntimeAnalysis::Trace::Recorder::Paths::Path 1>"
        end

        def site_running(&meanwhile)
          Struct.new(:meanwhile, :lineno) do
            def path
              meanwhile.call
              "app/foo.rb"
            end
          end.new(meanwhile, 12)
        end

        it "gives two threads that meet the same new route at once the one number" do
          other = nil
          site = site_running do
            other = Thread.new { paths.define(:a, 0, outer, location).id }
            Thread.pass while other.status == "run"
          end

          expect([paths.define(:a, 0, outer, site).id, other.value, paths.size]).to eq [1, 1, 1]
        end

        it "finds a route it holds without waiting for one that is being added" do
          paths.define(:a, 0, outer, location)
          found = nil
          site = site_running { found = Thread.new { paths.define(:a, 0, outer, location).id }.join(2)&.value }
          paths.define(:b, :a, inner, site)

          expect(found).to eq 1
        end

        it "returns the first definition when a path is defined again" do
          first = paths.define(:a, 0, outer, location)

          expect(paths.define(:a, 0, inner, nil)).to eq first
          expect(paths[:a]).to have_attributes(id: first.id, frame: outer)
        end

        it "keeps one copy of a frame, however many routes end in it" do
          first = paths.define(:a, 0, ["Foo", :outer, "app/foo.rb", 1, false], location)
          second = paths.define(:b, :a, ["Foo", :outer, "app/foo.rb", 1, false], location)

          expect(second.frame).to be(first.frame)
        end

        it "keeps no object for a route: a thousand of them add none that last" do
          frames = Array.new(10) { |i| ["Foo", :"m#{i}", "app/foo.rb", i, false] }
          frames.each_with_index { |frame, i| paths.define([:warm, i], 0, frame, location) }
          GC.start
          before = ObjectSpace.count_objects.values_at(:T_STRUCT, :T_OBJECT, :T_ARRAY).sum
          1000.times { |i| paths.define(i, i - 1, frames[i % 10], location) }
          GC.start

          expect(ObjectSpace.count_objects.values_at(:T_STRUCT, :T_OBJECT, :T_ARRAY).sum - before).to be < 100
        end

        it "defines a path recorded with no call site" do
          expect(paths.define(:a, 0, outer, nil)).to have_attributes(call_file: nil, call_line: nil)
        end
      end
    end
  end
end
