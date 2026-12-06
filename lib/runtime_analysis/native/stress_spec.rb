# frozen_string_literal: true

require "runtime_analysis/trace/recorder/paths"
require "runtime_analysis/native"
require "json"
require "tmpdir"

module RuntimeAnalysis
  module Native
    RSpec.describe CallSiteLogger, "under stress", :stress do
      let(:dir)  { Dir.mktmpdir("ra-stress") }
      let(:base) { File.join(dir, "queries.json") }
      after { FileUtils.remove_entry(dir) }

      def varied_fields(index)
        { stack_uuid: index, step: 1, path: varied_path(index % 45),
          call_file: "app/file_#{index % 7}.rb", call_line: index }
      end

      def route_as_given = (@route_as_given ||= Struct.new(:id, :parent, :frame, :call_file, :call_line))

      def varied_path(route)
        frame = ["Called#{route % 5}", "c#{route % 9}", "app/other_#{route % 3}.rb", route, route.odd?]
        route_as_given.new(route + 1, nil, frame, "app/file_#{route % 7}.rb", route)
      end

      def resolve(files)
        rows = in_segment_order(files).flat_map { |file| File.readlines(file).map { |line| JSON.parse(line) } }
        [rows_of(rows, op(:dict)).to_h { |row| [row[1], row[2]] }, rows_of(rows, op(:call))]
      end

      def in_segment_order(files)
        files.sort_by { |file| file[/\.(\d+)\z/, 1].to_i }
      end

      def rows_of(rows, kind)
        rows.select { |row| row[0] == kind }
      end

      def stream_groups(pid = Process.pid)
        Dir["#{base}.#{pid}.*.*"].group_by { |f| f[/\.(\d+\.\d+)\.\d+\z/, 1] }.values
      end

      it "keeps every record intact while GC stress and compaction move objects" do
        n = Integer(ENV.fetch("RA_GC_STRESS_N", "300"))
        logger = described_class.new(base)
        begin
          GC.stress = true
          n.times { |i| logger.log_call(**varied_fields(i)) }
        ensure
          GC.stress = false
        end
        GC.compact
        logger.finish!

        dict, records = resolve(Dir["#{base}.#{Process.pid}.*.*"])
        expect(records.map { |r| r[1] }).to eq(Array.new(n) { |i| i })
        records.each_with_index do |r, i|
          expect(dict[r[4]]).to eq("app/file_#{i % 7}.rb")
        end
      end

      it "never loses, duplicates, or cross-contaminates rows across concurrent rolling streams" do
        threads_count = 6
        per_thread = Integer(ENV.fetch("RA_THREAD_N", "250"))
        logger = described_class.new(base, rotation: RotationPolicy.new(max_trees: 20))

        threads = threads_count.times.map do |t|
          Thread.new do
            per_thread.times { |i| logger.log_call(**varied_fields(i).merge(stack_uuid: (t * 1_000_000) + i)) }
          end
        end
        threads.each(&:join)
        logger.finish!

        groups = stream_groups
        expect(groups.length).to eq threads_count

        all_uuids = []
        groups.each do |files|
          _dict, records = resolve(files)
          uuids = records.map { |r| r[1] }
          prefixes = uuids.map { |u| u / 1_000_000 }.uniq
          expect(prefixes.length).to eq 1
          expect(uuids.length).to eq per_thread
          all_uuids.concat(uuids)
        end

        expected = threads_count.times.flat_map { |t| Array.new(per_thread) { |i| (t * 1_000_000) + i } }
        expect(all_uuids.sort).to eq expected.sort
      end
    end
  end
end
