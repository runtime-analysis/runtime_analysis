# frozen_string_literal: true

require "runtime_analysis/trace/recorder/paths"
require "runtime_analysis/native"
require "json"
require "tmpdir"

module RuntimeAnalysis
  module Native
    RSpec.describe CallSiteLogger, "holding under stress", :stress do
      let(:dir)  { Dir.mktmpdir("ra-hold-stress") }
      let(:base) { File.join(dir, "queries.json") }
      let(:ring) { 8 * 1024 * 1024 }
      let(:logger) { described_class.new(base, hold: true, ring: ring) }
      let(:route) { Struct.new(:id, :parent, :frame, :call_file, :call_line) }

      after { FileUtils.remove_entry(dir) }

      def path(number)
        outer = route.new((number * 2) + 1, nil, ["Outer#{number}", "run", "app/outer_#{number % 3}.rb", number, false],
                          "app/main.rb", 1)
        route.new((number * 2) + 2, outer, ["Inner#{number}", "step", "app/inner_#{number % 5}.rb", number, true],
                  "app/outer_#{number % 3}.rb", 2)
      end

      def request(tree, calls)
        calls.times do |index|
          logger.log_call(stack_uuid: tree, step: index + 1, path: path((tree + index) % 40),
                          call_file: "app/outer_#{index % 3}.rb", call_line: index)
        end
      end

      def segments = Dir["#{base}.#{Process.pid}.*.*"]

      def rows(file) = File.readlines(file).map { |line| JSON.parse(line) }

      def calls(rows) = rows.select { |row| row.first == op(:call) }

      def defined(rows, kind) = rows.select { |row| row.first == kind }.to_h { |row| [row[1], row] }

      def expect_to_read_alone(rows)
        strings = defined(rows, op(:dict))
        paths = defined(rows, op(:path))
        calls(rows).each do |call|
          path = paths.fetch(call[3])
          expect(paths).to include(path[2])
          expect(strings).to include(call[4], path[3], path[5], path[6], path[8])
        end
      end

      it "writes each thread's failed requests whole and nothing of the healthy ones" do
        requests = Integer(ENV.fetch("RA_HOLD_REQUESTS", "200"))
        threads = Array.new(6) do |thread|
          Thread.new do
            requests.times do |index|
              tree = (thread * 1_000_000) + index
              request(tree, 5 + (index % 20))
              (index % 5).zero? ? logger.keep_held : logger.discard_held
            end
          end
        end
        threads.each(&:join)
        logger.finish!

        kept = segments.map { |file| rows(file) }
        expect(kept.length).to eq 6 * (requests / 5.0).ceil
        kept.each do |segment|
          trees = calls(segment).map { |row| row[1] }.uniq
          index = trees.first % 1_000_000
          expect(trees.length).to eq 1
          expect(index % 5).to eq 0
          expect(calls(segment).map { |row| row[2] }).to eq((1..(5 + (index % 20))).to_a)
          expect(segment[1][1]).to eq 0
          expect_to_read_alone(segment)
        end
      end

      context "with a ring smaller than a request" do
        let(:ring) { 4096 }

        it "accounts for every row of a request that wraps the ring, kept or lost" do
          threads = Array.new(4) do |thread|
            Thread.new do
              60.times do |index|
                request((thread * 1_000_000) + index, 300)
                index.even? ? logger.keep_held : logger.discard_held
              end
            end
          end
          threads.each(&:join)
          logger.finish!

          kept = segments.map { |file| rows(file) }
          expect(kept).not_to be_empty
          kept.each do |segment|
            expect(calls(segment).length + segment[1][1]).to eq 300
            expect(calls(segment).map { |row| row[1] }.uniq.length).to eq 1
            expect_to_read_alone(segment)
          end
        end
      end

      it "keeps every definition intact while GC stress and compaction move what it was copied from" do
        count = Integer(ENV.fetch("RA_GC_STRESS_N", "60"))
        begin
          GC.stress = true
          request(1, count)
        ensure
          GC.stress = false
        end
        GC.compact
        logger.keep_held
        logger.finish!

        segment = rows(segments.first)
        strings = segment.select { |row| row.first == op(:dict) }.map(&:last)
        expect(calls(segment).length).to eq count
        expect(strings).to include("Outer1", "Inner39", "step", "app/inner_4.rb", "app/main.rb")
        expect_to_read_alone(segment)
      end
    end
  end
end
