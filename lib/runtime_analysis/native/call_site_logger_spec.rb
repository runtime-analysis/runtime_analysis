# frozen_string_literal: true

require "runtime_analysis/native"
require "runtime_analysis/trace/recorder/paths"
require "json"
require "tmpdir"
require "timeout"

module RuntimeAnalysis
  module Native
    RSpec.describe CallSiteLogger do
      let(:dir)  { Dir.mktmpdir("ra-native") }
      let(:base) { File.join(dir, "queries.json") }
      subject    { described_class.new(base) }

      let(:recordings) { [subject] }

      after do
        recordings.each(&:finish!)
        FileUtils.remove_entry(dir)
      end

      def recording(**options)
        recordings.unshift(described_class.new(base, **options)).first
      end

      def opened_sinks
        [].tap do |sinks|
          allow(Sink).to receive(:open).and_wrap_original do |open, *args|
            open.call(*args).tap do |sink|
              sinks << sink
              yield sink if block_given?
            end
          end
        end
      end

      def wait_until = 400.times { yield ? break : sleep(0.002) }

      let(:route) { Struct.new(:id, :parent, :frame, :call_file, :call_line) }
      let(:outer) { route.new(1, nil, ["Foo", "outer", "app/foo.rb", 1, false], "app/main.rb", 9) }
      let(:inner) { route.new(2, outer, ["Bar", "inner", "app/bar.rb", 2, true], "app/foo.rb", 3) }

      def fields(uuid:, step:, path: inner)
        { stack_uuid: uuid, step: step, path: path, call_file: "app/foo.rb", call_line: 3 }
      end

      def stream_files(pid = Process.pid)
        Dir["#{base}.#{pid}.*.*"].sort_by { |file| file.split(".").last(2).map(&:to_i) }
      end

      def names(files = stream_files) = files.map { |file| file.delete_prefix("#{base}.") }

      def rows(pid = Process.pid, kind: nil)
        lines = stream_files(pid).flat_map { |f| File.readlines(f) }.map { |l| JSON.parse(l) }
        kind ? lines.select { |r| r.first == kind } : lines
      end

      def dictionary(pid = Process.pid)
        rows(pid, kind: op(:dict)).each_with_object({}) do |(_tag, id, str), h|
          h[str] = id
        end
      end

      describe "the rows it writes" do
        it "writes the call as its tree, step, path and call site" do
          subject.log_call(**fields(uuid: 11, step: 1))
          subject.finish!

          expect(rows(kind: op(:call))).to eq [[op(:call), 11, 1, 2, dictionary["app/foo.rb"], 3]]
        end

        it "defines a path and the ancestors it names before the first call that uses it" do
          subject.log_call(**fields(uuid: 11, step: 1))
          subject.finish!

          d = dictionary
          expect(rows.reject { |row| row.first == op(:dict) }.map(&:first))
            .to eq [9, op(:path), op(:path), op(:call)]
          expect(rows(kind: op(:path))).to eq [
            [op(:path), 1, 0, d["Foo"], false, d["outer"], d["app/foo.rb"], 1, d["app/main.rb"], 9],
            [op(:path), 2, 1, d["Bar"], true, d["inner"], d["app/bar.rb"], 2, d["app/foo.rb"], 3]
          ]
        end

        it "defines a path once, however many calls take it" do
          3.times { |i| subject.log_call(**fields(uuid: 11, step: i)) }
          subject.log_call(**fields(uuid: 11, step: 4, path: outer))
          subject.finish!

          expect(rows(kind: op(:path)).map { |row| row[1] }).to eq [1, 2]
        end

        it "interns each distinct string exactly once" do
          10.times { |i| subject.log_call(**fields(uuid: 11, step: i)) }
          subject.finish!

          expect(rows(kind: op(:dict)).length).to eq 7
        end

        it "writes -1 where a call was made from no line it can name" do
          subject.log_call(stack_uuid: 11, step: 1, path: inner, call_file: nil, call_line: nil)
          subject.finish!

          expect(rows(kind: op(:call))).to eq [[op(:call), 11, 1, 2, dictionary[nil], -1]]
        end

        it "writes -1 for the lines of a route recorded with none" do
          unplaced = route.new(3, nil, ["Foo", "outer", nil, nil, false], nil, nil)
          subject.log_call(**fields(uuid: 11, step: 1, path: unplaced))
          subject.finish!

          d = dictionary
          expect(rows(kind: op(:path)))
            .to eq [[op(:path), 3, 0, d["Foo"], false, d["outer"], d[nil], -1, d[nil], -1]]
        end

        it "tolerates a nil class (anonymous class)" do
          anonymous = route.new(3, nil, [nil, "outer", "app/foo.rb", 1, false], "app/main.rb", 9)
          expect { subject.log_call(**fields(uuid: 11, step: 1, path: anonymous)) }.not_to raise_error
          subject.finish!

          expect(rows(kind: op(:dict))).to include([op(:dict), an_instance_of(Integer), nil])
        end

        it "escapes a string as the sink written in Ruby does, so that it reads back as it was" do
          awkward = "GET \"/a\\b\"\n\r\t\b\f\u0001 café"
          subject.log_entry(stack_uuid: 11, entry_point: awkward)
          subject.finish!

          expect(dictionary).to include(awkward)
          expect(File.read(stream_files.first)).to include(JSON.generate(awkward))
        end

        it "coerces a Symbol method name to a string for the dictionary" do
          symbol = route.new(3, nil, ["Bar", :inner_sym, "app/bar.rb", 2, true], "app/main.rb", 9)
          subject.log_call(**fields(uuid: 11, step: 1, path: symbol))
          subject.finish!

          expect(rows(kind: op(:dict)).map(&:last)).to include("inner_sym")
        end

        it "tags a tier-2 tail with the tier, the true arg count, then interned argument classes" do
          subject.log_call(**fields(uuid: 11, step: 1).merge(arg_classes: %w[String Integer]))
          subject.finish!

          d = dictionary
          expect(rows(kind: op(:call)).first.last(4)).to eq [2, 2, d["String"], d["Integer"]]
        end

        it "tags a tier-3 tail with the receiver id then interleaved (class, object id) pairs" do
          subject.log_call(**fields(uuid: 11, step: 1).merge(
            arg_classes: %w[String Integer], receiver_id: 777, arg_ids: [111, 222]
          ))
          subject.finish!

          d = dictionary
          expect(rows(kind: op(:call)).first.last(7))
            .to eq [3, 2, 777, d["String"], 111, d["Integer"], 222]
        end

        it "records a tier-3 receiver id even for a call with no arguments" do
          subject.log_call(**fields(uuid: 11, step: 1).merge(arg_classes: [], receiver_id: 777, arg_ids: []))
          subject.finish!

          expect(rows(kind: op(:call)).first.last(3)).to eq [3, 0, 777]
        end

        it "records a tier-3 receiver id for a call whose arguments were not read" do
          subject.log_call(**fields(uuid: 11, step: 1).merge(receiver_id: 777))
          subject.finish!

          expect(rows(kind: op(:call)).first.last(3)).to eq [3, 0, 777]
        end

        let(:twenty) { Array.new(20) { |i| "Class#{i}" } }
        let(:stored) { twenty.first(16) }

        def defined_classes = dictionary.keys.grep(/\AClass\d+\z/)

        it "caps stored tier-2 arg ids at MAX_ARGS but records the true count" do
          subject.log_call(**fields(uuid: 11, step: 1).merge(arg_classes: twenty))
          subject.finish!

          rec = rows(kind: op(:call)).first
          expect(rec[6]).to eq 2
          expect(rec[7]).to eq 20
          expect(rec.drop(8)).to eq dictionary.values_at(*stored)
          expect(defined_classes).to eq stored
        end

        it "caps stored tier-3 (class, object id) pairs at MAX_ARGS but records the true count" do
          subject.log_call(**fields(uuid: 11, step: 1).merge(
            arg_classes: twenty, receiver_id: 777, arg_ids: (1..20).to_a
          ))
          subject.finish!

          rec = rows(kind: op(:call)).first
          expect(rec[6]).to eq 3
          expect(rec[7]).to eq 20
          expect(rec[8]).to eq 777
          expect(rec.drop(9)).to eq dictionary.values_at(*stored).zip(1..16).flatten
          expect(defined_classes).to eq stored
        end

        it "keeps a tier-1 call's width when no arg classes are given" do
          subject.log_call(**fields(uuid: 11, step: 1))
          subject.finish!

          expect(rows(kind: op(:call)).first.length).to eq 6
        end

        it "keeps that width for a call that was handed no arguments" do
          subject.log_call(**fields(uuid: 11, step: 1).merge(arg_classes: []))
          subject.finish!

          expect(rows(kind: op(:call)).first.length).to eq 6
        end

        it "writes a RETURN row keyed by tree and step with the interned return class and object id" do
          subject.log_return(stack_uuid: 11, step: 4, return_class: "String", return_id: 999)
          subject.finish!

          d = dictionary
          expect(rows(kind: op(:return)).first).to eq [op(:return), 11, 4, d["String"], 999]
        end

        it "appends an Array return's true size and (class, id) pairs, capped at 16" do
          elements = twenty.each_with_index.map { |name, i| [name, 100 + i] }
          subject.log_return(stack_uuid: 11, step: 4, return_class: "Array", return_id: 7,
                             elements: [20, elements])
          subject.finish!

          d = dictionary
          row = rows(kind: op(:return)).first
          expect(row[0, 6]).to eq [op(:return), 11, 4, d["Array"], 7, 20]
          expect(row[6..]).to eq(elements.first(16).flat_map { |name, id| [d[name], id] })
          expect(defined_classes).to eq stored
        end

        it "writes a tier-2 KWARGS row: tag, tree, step, tier, count, then (name, class) pairs" do
          subject.log_kwargs(stack_uuid: 11, step: 4, kwarg_classes: { limit: "Integer", name: "String" })
          subject.finish!

          d = dictionary
          expect(rows(kind: op(:kwargs)).first).to eq(
            [op(:kwargs), 11, 4, 2, 2, d["limit"], d["Integer"], d["name"], d["String"]]
          )
        end

        it "writes a tier-3 KWARGS row with an object id after each (name, class)" do
          subject.log_kwargs(stack_uuid: 11, step: 4, kwarg_classes: { limit: "Integer" }, kwarg_ids: { limit: 555 })
          subject.finish!

          d = dictionary
          expect(rows(kind: op(:kwargs)).first).to eq(
            [op(:kwargs), 11, 4, 3, 1, d["limit"], d["Integer"], 555]
          )
        end

        it "caps stored kwargs at MAX_ARGS but records the true count" do
          many = twenty.to_h { |name| [name.downcase.to_sym, name] }
          subject.log_kwargs(stack_uuid: 11, step: 4, kwarg_classes: many)
          subject.finish!

          rec = rows(kind: op(:kwargs)).first
          expect(rec[4]).to eq 20
          expect(rec.length).to eq 5 + (2 * 16)
          expect(defined_classes).to eq stored
        end

        it "gives a keyword the id the wrapper was given for its name, and defines the name once" do
          sinks = opened_sinks
          subject.log_entry(stack_uuid: 11, entry_point: "spec/foo_spec.rb:42")
          asked = subject.name_id(sinks.first.handle, "limit")
          subject.log_kwargs(stack_uuid: 11, step: 4, kwarg_classes: { limit: "Integer" })
          subject.finish!

          expect(rows(kind: op(:kwargs)).first[5]).to eq asked
          expect(rows(kind: op(:dict)).map(&:last).count("limit")).to eq 1
        end

        it "writes an ANSWERED row keyed by tree and step with the interned name" do
          subject.log_answered(stack_uuid: 11, step: 6, name: :payload_type)
          subject.finish!

          expect(rows(kind: op(:answered)).first).to eq(
            [op(:answered), 11, 6, dictionary["payload_type"]]
          )
        end

        it "writes an INNER_ENTRY row keyed by the tree with the interned identity" do
          subject.log_inner_entry(stack_uuid: 11, identity: "GET /books (BooksController#index)")
          subject.finish!

          expect(rows(kind: op(:inner_entry)).first)
            .to eq [op(:inner_entry), 11, dictionary["GET /books (BooksController#index)"]]
        end

        it "writes an ENTRY row keyed by the tree with the interned entry-point identity" do
          subject.log_entry(stack_uuid: 11, entry_point: "spec/foo_spec.rb:42")
          subject.finish!

          d = dictionary
          expect(rows(kind: op(:entry)).first).to eq(
            [op(:entry), 11, d["spec/foo_spec.rb:42"]]
          )
        end

        it "writes an UNWIND row keyed by tree and step with the interned exception class" do
          subject.log_unwind(stack_uuid: 11, step: 6, exception_class: "ArgumentError")
          subject.finish!

          d = dictionary
          expect(rows(kind: op(:unwind)).first).to eq(
            [op(:unwind), 11, 6, d["ArgumentError"], -1, -1, -1, -1]
          )
        end

        it "adds where it was raised and what was missing on what" do
          subject.log_unwind(stack_uuid: 11, step: 6, exception_class: "NoMethodError",
                             raised_at: ["/app/a.rb", 12], missing: %w[upcase NilClass])
          subject.finish!

          d = dictionary
          expect(rows(kind: op(:unwind)).first.drop(3)).to eq(
            [d["NoMethodError"], d["/app/a.rb"], 12, d["upcase"], d["NilClass"]]
          )
        end

        it "preserves a path's class_method flag as a JSON boolean" do
          subject.log_call(**fields(uuid: 11, step: 1))
          subject.finish!

          expect(rows(kind: op(:path)).map { |row| row[4] }).to eq [false, true]
        end
      end

      def segments
        stream_files.map { |file| File.readlines(file).map { |line| JSON.parse(line) } }
      end

      def calls_in(segment) = segment.select { |row| row.first == op(:call) }.map { |row| row[1, 2] }

      def trees_in(segment) = calls_in(segment).map(&:first).uniq

      describe "rotation" do
        it "rolls to a new segment when the tree-count threshold trips, numbering the segments from 0" do
          logger = recording(rotation: RotationPolicy.new(max_trees: 2))
          5.times { |i| logger.log_call(**fields(uuid: i, step: 1)) }
          logger.finish!

          expect(names).to eq %W[#{Process.pid}.1.0 #{Process.pid}.1.1 #{Process.pid}.1.2]
          expect(segments.map { |segment| trees_in(segment) }).to eq [[0, 1], [2, 3], [4]]
        end

        it "counts a tree once, at its first call, however many calls it has" do
          logger = recording(rotation: RotationPolicy.new(max_trees: 2))
          [1, 2].each { |tree| 3.times { |i| logger.log_call(**fields(uuid: tree, step: i + 1)) } }
          logger.finish!

          expect(segments.map { |segment| calls_in(segment) })
            .to eq [[[1, 1], [1, 2], [1, 3], [2, 1]], [[2, 2], [2, 3]]]
        end

        it "combines thresholds by :all" do
          logger = recording(rotation: RotationPolicy.new(max_trees: 2, max_age: 3600, mode: :all))
          5.times { |i| logger.log_call(**fields(uuid: i, step: 1)) }
          logger.finish!

          expect(stream_files.length).to eq 1
        end

        it "never rolls when no rotate thresholds are set" do
          logger = recording
          20.times { |i| logger.log_call(**fields(uuid: i, step: 1)) }
          logger.finish!

          expect(stream_files.length).to eq 1
        end

        it "rolls a segment by its age, counted from when the segment began" do
          logger = recording(rotation: RotationPolicy.new(max_age: 10))
          [0, 5, 10, 15, 20].each_with_index do |seconds, tree|
            allow(Platform).to receive(:monotonic_seconds).and_return(seconds)
            logger.log_call(**fields(uuid: tree, step: 1))
          end
          logger.finish!

          expect(segments.map { |segment| trees_in(segment) }).to eq [[0, 1, 2], [3, 4], []]
        end

        describe "by size" do
          let(:policy) { RotationPolicy.new(max_bytes: 200) }
          let(:more_than_a_segment) { "x" * 300 }

          def full_first_segment
            sinks = opened_sinks { |sink| Testing.stall_writer(sink, 30) }
            logger = recording(rotation: policy)
            logger.log_entry(stack_uuid: 0, entry_point: more_than_a_segment)
            wait_until { sinks.first.bytes_written >= 200 }
            [logger, sinks.first]
          end

          def entries = rows(kind: op(:entry)).map { |row| row[1] }

          it "asks for one new segment, however many rows come before the writer has started it" do
            logger, sink = full_first_segment
            Testing.stall_writer(sink, 30)
            6.times { |i| logger.log_entry(stack_uuid: i + 1, entry_point: "e") }
            logger.finish!

            expect(names).to eq %W[#{Process.pid}.1.0 #{Process.pid}.1.1]
            expect(entries).to eq (0..6).to_a
          end

          it "goes on rotating by size once the writer has started the segment it was asked for" do
            logger, sink = full_first_segment
            logger.log_entry(stack_uuid: 1, entry_point: "e")
            wait_until { sink.bytes_written < 200 }
            logger.log_entry(stack_uuid: 2, entry_point: more_than_a_segment)
            wait_until { stream_files.size == 3 || sink.bytes_written >= 200 }
            logger.log_entry(stack_uuid: 3, entry_point: "e")
            logger.finish!

            expect(names).to eq %W[#{Process.pid}.1.0 #{Process.pid}.1.1 #{Process.pid}.1.2]
            expect(entries).to eq [0, 1, 2, 3]
          end
        end

        it "defines in every segment the strings and paths its rows use, so it reads without the ones before it" do
          logger = recording(rotation: RotationPolicy.new(max_trees: 2))
          6.times { |i| logger.log_call(**fields(uuid: i, step: 1)) }
          logger.finish!

          undefined = segments.map do |segment|
            strings = segment.select { |row| row.first == op(:dict) }.map { |row| row[1] }
            paths = segment.select { |row| row.first == op(:path) }
            calls = segment.select { |row| row.first == op(:call) }
            used = paths.flat_map { |row| row.values_at(3, 5, 6, 8) } + calls.map { |row| row[4] }
            routes = calls.map { |row| row[3] } + paths.map { |row| row[2] } - [0]
            [used - strings, routes - paths.map { |row| row[1] }]
          end

          expect(segments.length).to eq 4
          expect(undefined).to all(eq [[], []])
        end

        it "keeps a string's id the same in every segment" do
          logger = recording(rotation: RotationPolicy.new(max_trees: 2))
          6.times { |i| logger.log_call(**fields(uuid: i, step: 1)) }
          logger.finish!

          ids = segments.flatten(1).select { |row| row.first == op(:dict) }
                        .group_by(&:last).transform_values { |rows| rows.map { |row| row[1] }.uniq }

          expect(ids["app/foo.rb"].length).to eq 1
          expect(ids.values).to all(have_attributes(length: 1))
        end
      end

      describe "a cap on what is retained" do
        def segment(name, age:, bytes: 10_000)
          path = "#{base}.#{name}"
          File.write(path, "x" * bytes)
          File.utime(Time.now - age, Time.now - age, path)
          path
        end

        def roll(**options)
          opened_sinks { |sink| Testing.hold_lock(sink, 5_000) }
          recording(rotation: RotationPolicy.new(max_trees: 1, **options)).log_call(**fields(uuid: 1, step: 1))
        ensure
          Testing.release_lock
        end

        def left = names(Dir["#{base}.*"].grep_v(/\.#{Process.pid}\.\d+\.\d+\z/)).sort

        it "drops the oldest closed segments over the cap, never a stream's newest" do
          segment("4242.12.9", age: 30)
          segment("4242.12.10", age: 20)
          segment("4242.12.11", age: 10)

          roll(retain: "25KB")

          expect(left).to eq %w[4242.12.10 4242.12.11]
        end

        it "stops as soon as what is left is the cap and no more" do
          segment("7.1.0", age: 30)
          segment("7.1.1", age: 20)
          segment("7.1.2", age: 10)

          roll(retain: 20_000)

          expect(left).to eq %w[7.1.1 7.1.2]
        end

        it "keeps the newest segment of every stream when the cap is smaller than those alone" do
          %w[4242.12.9 4242.12.10 4242.12.11 4242.3.2 77.1.2 77.1.10].each { |name| segment(name, age: 10) }

          roll(retain: 1)

          expect(left).to eq %w[4242.12.11 4242.3.2 77.1.10]
        end

        it "drops the segment written longest ago first, whichever stream and number it has" do
          segment("7.2.7", age: 30)
          segment("7.2.8", age: 5)
          segment("7.1.3", age: 10)
          segment("7.1.4", age: 5)

          roll(retain: 30_000)

          expect(left).to eq %w[7.1.3 7.1.4 7.2.8]
        end

        it "drops the lower numbered of two segments written at the same moment" do
          moment = Time.now - 60
          %w[7.1.2 7.1.10 7.1.11].each { |name| File.utime(moment, moment, segment(name, age: 0)) }

          roll(retain: 20_000)

          expect(left).to eq %w[7.1.10 7.1.11]
        end

        it "counts and drops segments only, not the other files beside them" do
          segment("7.1.0", age: 30)
          segment("7.1.1", age: 20)
          segment("notes", age: 40, bytes: 50_000)
          segment("7.1.0.part", age: 40, bytes: 50_000)

          roll(retain: "25KB")

          expect(left).to eq %w[7.1.0 7.1.0.part 7.1.1 notes]
        end

        it "leaves alone a file whose last number has a zero in front, which no segment's has" do
          segment("7.1.0", age: 30)
          segment("7.1.1", age: 20)
          segment("2026.11.08", age: 40, bytes: 50_000)
          segment("2026.11.09", age: 50, bytes: 50_000)

          roll(retain: "25KB")

          expect(left).to eq %w[2026.11.08 2026.11.09 7.1.0 7.1.1]
        end

        it "drops nothing when there is no cap" do
          segment("7.1.0", age: 30)
          segment("7.1.1", age: 20)

          roll

          expect(left).to eq %w[7.1.0 7.1.1]
        end
      end

      describe "when the sink drops what it is handed" do
        let(:late) { route.new(5, nil, ["Late", "arrive", "app/late.rb", 4, false], "app/main.rb", 12) }

        def while_the_writer_has_the_lock(sink)
          Testing.hold_lock(sink, 5_000)
          yield
        ensure
          Testing.release_lock
        end

        def ids(kind, *at) = rows(kind: kind).flat_map { |row| row.values_at(*at) }

        def dropping_the_next(sink, handed)
          first = true
          allow(sink).to receive(handed).and_wrap_original do |original, *args|
            Testing.hold_lock(sink, 5_000) if first
            original.call(*args)
            Testing.release_lock if first
            first = false
          end
        end

        def undefined_ids
          [ids(op(:path), 3, 5, 6, 8) + ids(op(:call), 4) - ids(op(:dict), 1),
           ids(op(:call), 3) - ids(op(:path), 1),
           ids(op(:path), 2) - ids(op(:path), 1) - [0]]
        end

        it "defines a route and its names again with the next call that takes it" do
          sinks = opened_sinks
          subject.log_call(**fields(uuid: 1, step: 1))
          while_the_writer_has_the_lock(sinks.first) { subject.log_call(**fields(uuid: 2, step: 1, path: late)) }
          subject.log_call(**fields(uuid: 3, step: 1, path: late))
          subject.finish!

          expect(rows(kind: op(:call)).map { |row| row[1] }).to eq [1, 3]
          expect(rows(kind: op(:path)).map { |row| row[1] }).to eq [1, 2, 5]
          expect(dictionary).to include("Late", "arrive", "app/late.rb")
          expect(undefined_ids).to eq [[], [], []]
        end

        it "writes no call that names a string the sink dropped, though it could take the call" do
          sinks = opened_sinks
          subject.log_call(**fields(uuid: 1, step: 1))
          dropping_the_next(sinks.first, :define)
          subject.log_call(**fields(uuid: 2, step: 1, path: late))
          subject.log_call(**fields(uuid: 3, step: 1, path: late))
          subject.finish!

          expect(rows(kind: op(:call)).map { |row| row[1] }).to eq [1, 3]
          expect(undefined_ids).to eq [[], [], []]
        end

        it "defines no route whose parent the sink dropped, and defines both with the next call" do
          sinks = opened_sinks
          subject.log_call(**fields(uuid: 1, step: 1, path: late))
          dropping_the_next(sinks.first, :write)
          subject.log_call(**fields(uuid: 2, step: 1))
          subject.log_call(**fields(uuid: 3, step: 1))
          subject.finish!

          expect(rows(kind: op(:path)).map { |row| row[1, 2] }).to eq [[5, 0], [1, 0], [2, 1]]
          expect(rows(kind: op(:call)).map { |row| row[1] }).to eq [1, 3]
          expect(undefined_ids).to eq [[], [], []]
        end

        it "defines again the name of a row of any other kind" do
          sinks = opened_sinks
          subject.log_call(**fields(uuid: 1, step: 1))
          while_the_writer_has_the_lock(sinks.first) { subject.log_entry(stack_uuid: 2, entry_point: "GET /late") }
          subject.log_entry(stack_uuid: 3, entry_point: "GET /late")
          subject.finish!

          expect(rows(kind: op(:entry))).to eq [[op(:entry), 3, dictionary["GET /late"]]]
        end

        it "gives the wrapper no id for a name it could not define, and the id once it has" do
          sinks = opened_sinks
          subject.log_call(**fields(uuid: 1, step: 1))
          refused = while_the_writer_has_the_lock(sinks.first) { subject.name_id(sinks.first.handle, "Customer") }
          given = subject.name_id(sinks.first.handle, "Customer")
          subject.finish!

          expect(refused).to be_nil
          expect(dictionary).to include("Customer" => given)
        end
      end

      describe "the id of a name" do
        it "gives the wrapper whose stream is this thread's the id of a name, defined in the segment" do
          sinks = opened_sinks
          subject.log_call(**fields(uuid: 11, step: 1))
          id = subject.name_id(sinks.first.handle, "Customer")
          subject.finish!

          expect(id).to be_an(Integer)
          expect(dictionary).to include("Customer" => id)
        end

        it "gives none to a wrapper whose stream is no longer this thread's, and writes nothing for it" do
          subject.log_call(**fields(uuid: 11, step: 1))
          other = Sink.open(File.join(dir, "other.json"), 64)

          expect(subject.name_id(other.handle, "Customer")).to be_nil
          other.close
          subject.finish!
          expect(dictionary).not_to include("Customer")
        end
      end

      describe "where it writes" do
        it "is under ./tmp/runtime_analysis when it is told of no path or directory" do
          Dir.chdir(dir) do
            logger = described_class.new
            logger.log_call(**fields(uuid: 11, step: 1))
            logger.finish!
          end

          written = Dir[File.join(dir, "tmp/runtime_analysis/native_query_parameters.json.#{Process.pid}.*")]
          expect(written.size).to eq 1
        end

        it "is query_parameters.json and its segments in the recording directory it is given, which it makes" do
          logger = described_class.new(nil, recording_dir: File.join(dir, "made/rec"))
          logger.log_call(**fields(uuid: 11, step: 1))
          logger.finish!

          expect(Dir.children(File.join(dir, "made/rec"))).to eq ["query_parameters.json.#{Process.pid}.1.0"]
        end
      end

      describe "per-thread streams" do
        it "writes a separate segment per thread, each with its own dictionary" do
          threads = 2.times.map do |t|
            Thread.new { 3.times { |i| subject.log_call(**fields(uuid: t, step: i)) } }
          end
          threads.each(&:join)
          subject.finish!

          expect(stream_files.length).to eq 2

          uuids_per_file = stream_files.map do |f|
            File.readlines(f).map { |l| JSON.parse(l) }
                .select { |r| r.first == op(:call) }.map { |r| r[1] }.uniq
          end
          expect(uuids_per_file.sort).to eq [[0], [1]]
        end

        it "gives each thread a ring of the size it was told, which a writer that falls behind overflows" do
          opened_sinks { |sink| Testing.stall_writer(sink, 30) }
          before = Native.stats[:dropped]
          logger = recording(ring: 1024)
          100.times { |i| logger.log_call(**fields(uuid: 1, step: i + 1)) }

          expect(Native.stats[:dropped] - before).to be > 50
        end

        it "makes its directory again for a recording begun after it has finished" do
          logger = described_class.new(File.join(dir, "made/queries.json"))
          logger.log_call(**fields(uuid: 1, step: 1))
          logger.finish!
          FileUtils.remove_entry(File.join(dir, "made"))
          logger.log_call(**fields(uuid: 2, step: 1))
          logger.finish!

          expect(Dir.children(File.join(dir, "made"))).to eq ["queries.json.#{Process.pid}.2.0"]
        end

        it "starts afresh after it has finished, in the next of the thread's streams" do
          subject.log_call(**fields(uuid: 1, step: 1))
          subject.finish!
          subject.log_call(**fields(uuid: 2, step: 1))
          subject.finish!

          expect(names).to eq %W[#{Process.pid}.1.0 #{Process.pid}.2.0]
          expect(segments.map { |segment| trees_in(segment) }).to eq [[1], [2]]
        end

        it "leaves another logger's streams as they are when it finishes having recorded nothing" do
          subject.log_call(**fields(uuid: 1, step: 1))
          described_class.new(File.join(dir, "idle.json")).finish!
          subject.log_call(**fields(uuid: 1, step: 2))
          subject.finish!

          expect(calls_in(segments.first)).to eq [[1, 1], [1, 2]]
        end
      end

      describe "reaping dead threads' streams" do
        it "closes a dead thread's stream when the next thread opens one, and keeps live ones" do
          base_streams = Native.stats[:streams]
          dead = Thread.new { subject.log_call(**fields(uuid: 1, step: 1)) }
          dead.join
          expect(Native.stats[:streams]).to eq(base_streams + 1)

          subject.log_call(**fields(uuid: 2, step: 1))
          expect(Native.stats[:streams]).to eq(base_streams + 1)

          subject.finish!
          expect(Native.stats[:streams]).to eq(base_streams)
          expect(stream_files.length).to eq 2
        end

        it "leaves a living thread's stream open and closes it at the finish" do
          base_streams = Native.stats[:streams]
          subject.log_call(**fields(uuid: 1, step: 1))
          Thread.new { subject.log_call(**fields(uuid: 2, step: 1)) }.join
          subject.log_call(**fields(uuid: 1, step: 2))
          subject.finish!

          expect(Native.stats[:streams]).to eq(base_streams)
          expect(segments.map { |segment| calls_in(segment) }).to eq [[[1, 1], [1, 2]], [[2, 1]]]
        end
      end

      describe "self-heal after a disabled sink" do
        it "closes the dead stream and opens a fresh one at the next call tree, not in the middle of one" do
          sinks = opened_sinks
          before = Native.stats[:streams]
          subject.log_call(**fields(uuid: 1, step: 1))
          allow(sinks.first).to receive(:disabled?).and_return(true)
          subject.log_call(**fields(uuid: 1, step: 2))
          subject.log_call(**fields(uuid: 2, step: 1))
          subject.log_call(**fields(uuid: 3, step: 1))
          open_after = Native.stats[:streams] - before
          subject.finish!

          expect(open_after).to eq 1
          expect(names).to eq %W[#{Process.pid}.1.0 #{Process.pid}.2.0]
          expect(segments.map { |segment| calls_in(segment) }).to eq [[[1, 1], [1, 2]], [[2, 1], [3, 1]]]
        end

        it "opens a stream at the thread's next row when there was no memory for the one that replaces it" do
          sinks = opened_sinks
          subject.log_call(**fields(uuid: 1, step: 1))
          allow(sinks.first).to receive(:disabled?).and_return(true)
          Testing.refuse(:calloc, 1)

          expect { subject.log_call(**fields(uuid: 2, step: 1)) }.to raise_error(Errors.out_of_memory)
          subject.log_call(**fields(uuid: 3, step: 1))
          subject.finish!

          expect(segments.map { |segment| calls_in(segment) } - [[]]).to eq [[[1, 1]], [[3, 1]]]
        end
      end

      describe "while another thread is part way through a change" do
        def waiting(&asks)
          Thread.new(&asks).tap { |thread| Thread.pass until thread.stop? }
        end

        it "counts the largest request once a disabled stream has been replaced, not while it is half gone" do
          sinks = opened_sinks
          closing = Queue.new
          replace = Queue.new
          healer = Thread.new do
            subject.log_call(**fields(uuid: 1, step: 1))
            allow(sinks.first).to receive(:disabled?).and_return(true)
            allow(sinks.first).to receive(:close).and_wrap_original do |close|
              close.call.tap do
                closing << true
                replace.pop
              end
            end
            subject.log_call(**fields(uuid: 2, step: 1))
          end
          closing.pop
          asker = waiting { subject.largest_request }
          replace << true

          expect(asker.value).to eq 0
          healer.join
        end

        it "closes a stream that was being opened as it was asked to finish" do
          opening = Queue.new
          open = Queue.new
          allow(Sink).to receive(:open).and_wrap_original do |original, *args|
            opening << true
            open.pop
            original.call(*args)
          end
          before = Native.stats[:streams]
          opener = Thread.new { subject.name_id(-1, "Customer") }
          opening.pop
          finisher = waiting { subject.finish! }
          open << true
          [opener, finisher].each(&:join)

          expect(Native.stats[:streams]).to eq before
        end
      end

      describe "forking", :fork do
        def in_child
          child = fork do
            yield
            exit!(0)
          end
          Timeout.timeout(5) { Process.wait2(child).last.success? } or raise "the child failed"
          child
        rescue Errors.timed_out
          Process.kill("KILL", child)
          Process.wait(child)
          raise
        end

        def said = File.read(File.join(dir, "said"))

        def say(what) = File.write(File.join(dir, "said"), what)

        it "has a child that finishes before it has logged drop what it inherited, and leaves the parent's whole" do
          3.times { |i| subject.log_call(**fields(uuid: 1, step: i)) }

          child = in_child do
            subject.finish!
            say(Native.stats[:streams])
          end
          2.times { |i| subject.log_call(**fields(uuid: 1, step: 3 + i)) }
          subject.finish!

          expect(rows(Process.pid, kind: op(:call)).map { |row| row[2] }).to eq [0, 1, 2, 3, 4]
          expect(stream_files(child)).to be_empty
          expect(said).to eq "0"
        end

        it "lets a child finish that was forked while its parent's writer had the stream's lock" do
          sinks = opened_sinks
          subject.log_call(**fields(uuid: 1, step: 1))
          Testing.hold_lock(sinks.first, 5_000)

          expect { in_child { subject.finish! } }.not_to raise_error
        ensure
          Testing.release_lock
        end

        it "has a child that records count its own streams and none of its parent's" do
          subject.log_call(**fields(uuid: 1, step: 1))

          in_child do
            subject.log_call(**fields(uuid: 2, step: 1))
            say(Native.stats[:streams])
            subject.finish!
          end

          expect(said).to eq "1"
        end

        it "produces a self-contained stream per process with no lost or duplicated rows" do
          3.times { |i| subject.log_call(**fields(uuid: 1, step: i)) }

          child = in_child do
            5.times { |i| subject.log_call(**fields(uuid: 2, step: i)) }
            subject.finish!
          end

          2.times { |i| subject.log_call(**fields(uuid: 1, step: 3 + i)) }
          subject.finish!

          parent_uuids = rows(Process.pid, kind: op(:call)).map { |r| r[1] }
          child_uuids  = rows(child, kind: op(:call)).map { |r| r[1] }

          expect(parent_uuids).to eq([1] * 5)
          expect(child_uuids).to eq([2] * 5)

          expect(dictionary(Process.pid)).to include("app/foo.rb")
          expect(dictionary(child)).to include("app/foo.rb")
        end
      end
    end
  end
end
