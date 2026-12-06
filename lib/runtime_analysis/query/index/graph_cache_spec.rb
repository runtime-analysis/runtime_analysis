# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "runtime_analysis/query/index/graph_cache"

module RuntimeAnalysis
  module Query
    module Index
      RSpec.describe GraphCache do
        subject(:cache) { described_class.new }

        let(:dir) { File.join(Dir.mktmpdir("ra-graphs"), "recording") }
        let(:stream) { File.join(dir, "query_parameters.json") }

        before do
          rows = [[0, 1, "K"], [0, 2, "k.rb"], [0, 3, "a"], [0, 4, "(main)"],
                  [1, "7-1", 1, 2, 1, 4, false, 4, 2, 1, 1, false, 3, 2, 5]]
          FileUtils.mkdir_p(dir)
          File.write(stream, rows.map { |row| "#{row.to_json}\n" }.join)
        end

        after { FileUtils.rm_rf(File.dirname(dir)) }

        it "builds the graph of a recording" do
          expect(cache.load(dir).method("K#a")).not_to be_nil
        end

        it "hands back the same graph while the recording's files are unchanged" do
          expect(cache.load(dir)).to be(cache.load(dir))
        end

        it "knows a recording however its path is written" do
          expect(cache.load(File.join(dir, "..", "recording"))).to be(cache.load(dir))
        end

        it "reads the recording again once one of its files has changed" do
          first = cache.load(dir)
          File.utime(Time.now + 60, Time.now + 60, stream)

          expect(cache.load(dir)).not_to be(first)
        end

        it "reads the recording again when a file changed size within the same second" do
          first = cache.load(dir)
          written = File.mtime(stream)
          File.write(stream, "#{File.read(stream)}\n")
          File.utime(written, written, stream)

          expect(cache.load(dir)).not_to be(first)
        end

        it "reads the recording again when a file has another name" do
          first = cache.load(dir)
          File.rename(stream, "#{stream}.7.1.0")

          expect(cache.load(dir)).not_to be(first)
        end

        it "ignores what sits in the recording's subdirectories, such as the completion lists" do
          first = cache.load(dir)
          FileUtils.mkdir_p(File.join(dir, ".ra"))
          File.write(File.join(dir, ".ra", "methods.tsv"), "A#b\t1 call\n")

          expect(cache.load(dir)).to be(first)
        end

        it "keeps recordings apart" do
          other = File.join(File.dirname(dir), "other")
          FileUtils.cp_r(dir, other)

          expect(cache.load(other)).not_to be(cache.load(dir))
        end
      end
    end
  end
end
