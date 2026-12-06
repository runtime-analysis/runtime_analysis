# frozen_string_literal: true

require "json"
require "tmpdir"
require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        RSpec.describe Stream do
          around do |example|
            Dir.mktmpdir do |dir|
              @dir = dir
              example.run
            end
          end

          def write(name, *rows)
            File.write(File.join(@dir, name), rows.map { |row| "#{row.to_json}\n" }.join)
          end

          def rows_of(stream)
            [].tap { |rows| stream.each_row { |row| rows << row } }
          end

          describe ".held?" do
            it "is true for a segment errors-only recording kept, wherever its HELD row is" do
              write("kept", [9, 1], [0, 4, "K"], [10, 0, 1_795_850_600])

              expect(described_class.held?(File.join(@dir, "kept"))).to be true
            end

            it "is false for a segment of full recording, whatever its rows hold" do
              write("full", [9, 1], [0, 10, "[10,"], [1, 10, 0], [100, 1])

              expect(described_class.held?(File.join(@dir, "full"))).to be false
            end
          end

          describe ".discover" do
            it "finds one stream per process and thread, in the order of their numbers" do
              %w[20.100.0 9.50.0 20.3.0 20.10.0 20.7.0 20.31.0].each do |segment|
                write("query_parameters.json.#{segment}")
              end

              expect(described_class.discover(@dir).map { |stream| [stream.pid, stream.tid] })
                .to eq [[9, 50], [20, 3], [20, 7], [20, 10], [20, 31], [20, 100]]
            end

            it "gives a stream its segments in the order they were written" do
              12.times { |seq| write("query_parameters.json.20.3.#{seq}") }

              expect(described_class.discover(@dir).map { |stream| stream.paths.map { |path| File.basename(path) } })
                .to eq [(0..11).map { |seq| "query_parameters.json.20.3.#{seq}" }]
            end

            it "reads a number written with leading zeros as the decimal it is" do
              write("query_parameters.json.010.08.0")

              expect(described_class.discover(@dir).map { |stream| [stream.pid, stream.tid] }).to eq [[10, 8]]
            end

            it "puts the single file of a stream without a process or thread first" do
              write("query_parameters.json")
              write("query_parameters.json.1.1.0")

              expect(described_class.discover(@dir).map { |stream| [stream.pid, stream.tid, stream.paths] })
                .to eq [[nil, nil, [File.join(@dir, "query_parameters.json")]],
                        [1, 1, [File.join(@dir, "query_parameters.json.1.1.0")]]]
            end

            it "finds no stream among the other files a recording holds" do
              %w[run.20.json query_parameters.json.20.3 query_parameters.json.20.3.x old.query_parameters.json.20.3.0]
                .each { |name| write(name) }

              expect(described_class.discover(@dir)).to eq []
            end
          end

          describe "#each_row" do
            let(:names) { [[0, 1, "K"], [0, 2, "k.rb"], [0, 3, "a"]] }
            let(:call) { [1, 4, 1, 2, 1, 1, false, 3, 2, 1, 1, false, 3, 2, 5] }

            it "reads a later segment with the names an earlier one defined, and names trees by the stream's pid" do
              write("query_parameters.json.20.3.0", *names)
              write("query_parameters.json.20.3.1", call)
              rows = rows_of(described_class.discover(@dir).first)

              expect(rows.map { |row| [row.uuid, row.callee.identity, row.call_file] }).to eq [["20-4", "K#a", "k.rb"]]
            end

            it "starts each stream with no names of another's" do
              write("query_parameters.json.20.3.0", *names)
              write("query_parameters.json.20.4.0", call)
              rows = rows_of(described_class.discover(@dir).last)

              expect(rows.map { |row| row.callee.identity }).to eq ["#"]
            end

            it "skips a line that is not a whole row and reads on" do
              whole = [*names, [1, "7-1", *call.drop(2)]].map(&:to_json)
              File.write(File.join(@dir, "query_parameters.json"),
                         [*whole[0, 3], "[1,\"7-1\",2,2", whole.last].join("\n"))
              rows = rows_of(described_class.discover(@dir).first)

              expect(rows.map { |row| [row.uuid, row.callee.identity] }).to eq [["7-1", "K#a"]]
            end
          end
        end
      end
    end
  end
end
