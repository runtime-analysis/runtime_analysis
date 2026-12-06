# frozen_string_literal: true

require "runtime_analysis/native"
require "json"
require "tmpdir"
require "open3"

module RuntimeAnalysis
  module Native
    RSpec.describe Sink, "holding rows until told to keep them" do
      let(:dir) { Dir.mktmpdir("ra-held") }
      let(:capacity) { 64 }
      subject(:sink) { described_class.hold(capacity) }

      after do
        sink.close
        FileUtils.remove_entry(dir)
      end

      let(:strings) { ["app/a.rb", "A", "go", "B", "stop", "never named", "GET /a", "NoMethodError"] }

      def define_routes
        strings.each_with_index { |string, id| sink.define(id, string) }
        sink.write(op(:path), [1, 0, 1, 0, 2, 0, 1, 0, 9])
        sink.write(op(:path), [2, 1, 3, 0, 4, 0, 5, 0, 2])
        sink.write(op(:path), [3, 0, 5, 0, 5, 0, 7, 0, 1])
      end

      def call(tree, step, path: 1)
        sink.write(op(:call), [tree, step, path, 0, 3])
      end

      def segment(seq = 0) = File.join(dir, "held.1.1.#{seq}")

      def rows(seq = 0)
        File.readlines(segment(seq)).map { |line| JSON.parse(line) }
      end

      def kept(seq = 0, kind:)
        rows(seq).select { |row| row.first == kind }
      end

      it "writes nothing for a request that is discarded" do
        define_routes
        call(1, 1)
        sink.discard
        sink.close

        expect(Dir.children(dir)).to be_empty
      end

      it "writes a kept request as a segment of its own, marked as one" do
        define_routes
        call(1, 1)
        before = Time.now.to_i
        expect(sink.keep(segment)).to be true
        sink.close

        format, held, = rows
        expect(format).to eq [9, FORMAT_VERSION]
        expect(held).to match [op(:held), 0, a_value_between(before, Time.now.to_i)]
        expect(rows.last).to eq [op(:call), 1, 1, 1, 0, 3]
      end

      it "counts a segment it cannot open, says so once, and writes the request after it" do
        script = <<~RUBY
          require "runtime_analysis/native"
          dir, err = ARGV
          $stderr.reopen(err, "w")
          sink = RuntimeAnalysis::Native::Sink.hold(64)
          sink.define(0, "app/a.rb")
          sink.write(6, [1, 0, 0, 0, 0, 0, 1, 0, 9])
          2.times do |n|
            sink.write(7, [n + 1, 1, 1, 0, 3])
            sink.keep("/ra-no-such-dir/held.1.1.\#{n}")
          end
          sink.write(7, [3, 1, 1, 0, 3])
          sink.keep(File.join(dir, "held.1.1.2"))
          sink.close
          print RuntimeAnalysis::Native.stats[:write_errors]
        RUBY
        command = [RbConfig.ruby, *TestingBuild.load_path, "-e", script, dir, File.join(dir, "err")]
        errors, status = Open3.capture2(*command)

        expect(status).to be_success
        expect(errors).to eq "2"
        expect(File.readlines(File.join(dir, "err")).grep(/could not open segment/).length).to eq 1
        expect(rows(2).last).to eq [op(:call), 3, 1, 1, 0, 3]
      end

      describe "#held" do
        def held_rows(most)
          words, left_out = sink.held(most)
          rows = []
          numbers = words.unpack("q*")
          until numbers.empty?
            length = numbers.first >> Native.rows.fetch(:shift)
            rows << numbers.shift(length)
          end
          [rows, left_out]
        end

        it "hands over the rows of the request being held, as the ring has them" do
          define_routes
          call(1, 1)
          sink.write(op(:return), [1, 1, 3, 77])
          rows, left_out = held_rows(1_000)

          expect(left_out).to eq 0
          expect(rows.map { |row| row.first & 0xff }).to eq [Native.rows.fetch(:call), Native.rows.fetch(:return)]
          expect(rows.first[1..]).to eq [1, 1, 1, 0, 3]
          expect(rows.last[1, 4]).to eq [1, 1, 3, 77]
        end

        it "hands over nothing of a request that was discarded or kept" do
          define_routes
          call(1, 1)
          sink.discard
          call(2, 1)
          sink.keep(segment)
          call(3, 1)

          rows, = held_rows(1_000)
          expect(rows.map { |row| row[1] }).to eq [3]
        end

        it "hands over the newest whole rows when asked for fewer words than are held" do
          define_routes
          5.times { |step| call(1, step + 1) }
          rows, left_out = held_rows(13)

          expect(rows.map { |row| row[2] }).to eq [4, 5]
          expect(left_out).to eq 3
        end

        context "when the request has run off the end of the ring and on from its start" do
          let(:capacity) { 2 }

          it "reads the rows the ring still has, in order" do
            define_routes
            30.times { |step| call(1, step + 1) }
            rows, left_out = held_rows(100_000)

            expect(left_out).to eq 0
            expect(rows.map { |row| row[2] }).to eq((10..30).to_a)
          end
        end

        it "is nil for a stream that writes every row" do
          written = described_class.open(File.join(dir, "all.1.1.0"), capacity)

          expect(written.held(100)).to be_nil
        ensure
          written.close
        end
      end

      it "defines the strings and paths its rows name, and no others" do
        define_routes
        call(1, 1)
        sink.keep(segment)
        sink.close

        expect(kept(kind: op(:dict))).to eq [[op(:dict), 0, "app/a.rb"], [op(:dict), 1, "A"], [op(:dict), 2, "go"]]
        expect(kept(kind: op(:path))).to eq [[op(:path), 1, 0, 1, false, 2, 0, 1, 0, 9]]
      end

      it "defines a path's ancestors ahead of it" do
        define_routes
        call(1, 2, path: 2)
        sink.keep(segment)
        sink.close

        expect(kept(kind: op(:path)).map { |row| row[1] }).to eq [1, 2]
        expect(kept(kind: op(:dict)).map(&:last)).to eq ["app/a.rb", "A", "go", "B", "stop"]
      end

      it "defines what an unwind and an entry row name" do
        define_routes
        sink.write(op(:entry), [1, 6])
        call(1, 1)
        sink.write(op(:unwind), [1, 1, 7, 0, 12, -1, -1])
        sink.keep(segment)
        sink.close

        expect(kept(kind: op(:dict)).map(&:last)).to include("GET /a", "NoMethodError")
        expect(rows.last(3).map(&:first)).to eq [op(:entry), op(:call), op(:unwind)]
      end

      it "defines the name an answered row gives" do
        define_routes
        sink.define(8, "payload_type")
        call(1, 1)
        sink.write(op(:answered), [1, 1, 8])
        sink.keep(segment)
        sink.close

        expect(kept(kind: op(:dict))).to include([op(:dict), 8, "payload_type"])
        expect(rows.last).to eq [op(:answered), 1, 1, 8]
      end

      it "defines the classes of a call's values and the names of its keywords" do
        define_routes
        sink.write(op(:call), [1, 1, 1, 0, 3, 2, 1, 3])
        sink.write(op(:kwargs), [1, 1, 2, 1, 4, 7])
        sink.keep(segment)
        sink.close

        expect(kept(kind: op(:dict)).map(&:last)).to eq ["app/a.rb", "A", "go", "B", "stop", "NoMethodError"]
        expect(rows.last).to eq [op(:kwargs), 1, 1, 2, 1, 4, 7]
      end

      it "defines what the last of a great many definitions named, and the first" do
        define_routes
        (8...1200).each { |id| sink.define(id, "string #{id}") }
        (4...1200).each { |id| sink.write(op(:path), [id, 0, id, 0, 2, 0, 1, 0, 9]) }
        call(1, 1, path: 1199)
        call(1, 2)
        sink.keep(segment)
        sink.close

        expect(kept(kind: op(:path)).map { |row| row[1] }).to eq [1, 1199]
        expect(kept(kind: op(:dict)).map(&:last)).to eq ["app/a.rb", "A", "go", "string 1199"]
      end

      it "writes a request that names no path, on a stream that has defined none" do
        sink.define(6, "GET /a")
        sink.write(op(:entry), [1, 6])
        sink.keep(segment)
        sink.close

        expect(rows.drop(2)).to eq [[op(:dict), 6, "GET /a"], [op(:entry), 1, 6]]
      end

      it "writes a row as it is when the path it names was never defined" do
        define_routes
        call(1, 1, path: 99)
        sink.keep(segment)
        sink.close

        expect(kept(kind: op(:path))).to be_empty
        expect(rows.last).to eq [op(:call), 1, 1, 99, 0, 3]
      end

      it "writes every definition once the ids run past four thousand million" do
        define_routes
        sink.define(2**32, "far")
        call(1, 1)
        sink.keep(segment)
        sink.close

        expect(kept(kind: op(:dict)).map(&:last)).to eq [*strings, "far"]
        expect(kept(kind: op(:path)).map { |row| row[1] }).to eq [1]
      end

      it "counts a definition with no id as dropped" do
        expect { sink.define(-1, "nameless") }.to change { sink.dropped }.by(1)
      end

      it "defines a string again in each kept request that names it" do
        define_routes
        call(1, 1)
        sink.keep(segment(0))
        call(2, 1)
        sink.keep(segment(1))
        sink.close

        expect(kept(1, kind: op(:dict))).to eq kept(0, kind: op(:dict))
        expect(kept(1, kind: op(:call))).to eq [[op(:call), 2, 1, 1, 0, 3]]
      end

      it "keeps a failed request apart from the healthy ones around it" do
        define_routes
        call(1, 1)
        sink.discard
        call(2, 1)
        sink.keep(segment)
        call(3, 1)
        sink.discard
        sink.close

        expect(Dir.children(dir)).to eq [File.basename(segment)]
        expect(kept(kind: op(:call)).map { |row| row[1] }).to eq [2]
      end

      it "gives the segment its name only once it is whole, over anything a dead writer left half done" do
        File.write("#{segment}.part", "[7,99,")
        define_routes
        call(1, 1)
        sink.keep(segment)
        sink.close

        expect(Dir.children(dir)).to eq [File.basename(segment)]
        expect(rows.first).to eq [9, FORMAT_VERSION]
      end

      it "says so when there was nothing to keep" do
        define_routes

        expect(sink.keep(segment)).to be false
        sink.close
        expect(Dir.children(dir)).to be_empty
      end

      it "discards what is still held when it is closed" do
        define_routes
        call(1, 1)
        sink.close

        expect(Dir.children(dir)).to be_empty
      end

      it "has nothing to keep or discard on a stream that writes every row" do
        written = described_class.open(File.join(dir, "all.1.1.0"), capacity)
        written.write(op(:call), [1, 1, 1, 0, 3])

        expect(written.keep(segment)).to be false
        expect(written.discard).to be_nil
        written.close
        expect(File.readlines(File.join(dir, "all.1.1.0")).size).to eq 2
        expect(File.exist?(segment)).to be false
      end

      def stderr_during
        errors = File.join(dir, "stderr")
        runner = $stderr.dup
        $stderr.reopen(errors, "w")
        yield
        File.read(errors)
      ensure
        $stderr.reopen(runner)
        runner.close
      end

      it "counts a segment it cannot give its name, says so, and leaves what it wrote beside the name" do
        taken = File.join(dir, "taken")
        Dir.mkdir(taken)
        File.write(File.join(taken, "by something"), "")
        define_routes
        call(1, 1)
        before = Native.stats[:write_errors]
        said = stderr_during do
          sink.keep(taken)
          sink.close
        end

        expect(Native.stats[:write_errors] - before).to eq 1
        expect(said).to match(/could not name segment #{Regexp.escape(taken)}/)
        expect(File.readlines("#{taken}.part").last).to eq "[7,1,1,1,0,3]\n"
      end

      aborts = Testing.aborts_on_invariant? && "this build aborts on an invariant"

      describe "a kept request with a row that makes no sense", skip: aborts do
        let(:no_such_tier) { [1, 1, 1, 0, 3, 5, 0] }

        def wait_until = 400.times { yield ? break : sleep(0.002) }

        it "leaves no segment behind, half written or whole, and disables the stream" do
          define_routes
          sink.write(op(:call), no_such_tier)
          stderr_during do
            sink.keep(segment)
            wait_until { sink.disabled? }
          end

          expect(sink.disabled?).to be true
          expect(Dir.children(dir) - ["stderr"]).to be_empty
        end

        it "keeps nothing more, not even rows it held before, and counts what it is handed as dropped" do
          define_routes
          Testing.stall_writer(sink, 20)
          sink.write(op(:call), no_such_tier)
          stderr_during do
            sink.keep(segment(0))
            call(2, 1)
            wait_until { sink.disabled? }
          end

          expect { call(2, 2) }.to change { sink.dropped }.by(1)
          expect(sink.keep(segment(1))).to be false
        end

        it "writes none of the requests that were waiting behind it" do
          define_routes
          Testing.stall_writer(sink, 20)
          sink.write(op(:call), no_such_tier)
          queued = stderr_during do
            sink.keep(segment(0))
            call(2, 1)
            @second = sink.keep(segment(1))
            sink.close
          end

          expect(@second).to be true
          expect(queued).to match(/invariant failed/)
          expect(Dir.children(dir) - ["stderr"]).to be_empty
        end
      end

      it "takes no rotation" do
        define_routes
        call(1, 1)
        sink.roll(segment(5))
        sink.close

        expect(Dir.children(dir)).to be_empty
      end

      def held_steps = sink.held(1_000_000).first.unpack("q*").each_slice(6).map { |row| row[2] }

      context "when it is asked for a ring with no room at all" do
        let(:capacity) { 0 }

        it "has the least a ring can be, which holds a request's newest twenty-one calls" do
          define_routes
          30.times { |step| call(1, step + 1) }

          expect(held_steps).to eq((10..30).to_a)
        end
      end

      context "when it is asked for no size of ring" do
        let(:capacity) { nil }

        it "has the usual one, which holds thousands of calls" do
          define_routes
          5_000.times { |step| call(1, step + 1) }

          expect(held_steps).to eq((1..5_000).to_a)
        end
      end

      context "when a request is larger than the ring" do
        let(:capacity) { 2 }
        let(:room) { 128 / 6 }

        it "drops its oldest rows and says how many" do
          define_routes
          30.times { |step| call(1, step + 1) }
          sink.keep(segment)
          sink.close

          expect(kept(kind: op(:call)).map { |row| row[2] }).to eq(((31 - room)..30).to_a)
          expect(kept(kind: op(:held)).first[1]).to eq 30 - room
        end

        it "counts the rows dropped from a kept request, and none from a discarded one" do
          define_routes
          30.times { |step| call(1, step + 1) }
          sink.discard
          expect(sink.dropped).to eq 0

          30.times { |step| call(2, step + 1) }
          sink.keep(segment)
          expect(sink.dropped).to eq 30 - room
        end

        it "keeps the entry row of a tree whose first rows were dropped" do
          define_routes
          sink.write(op(:entry), [1, 6])
          30.times { |step| call(1, step + 1) }
          sink.keep(segment)
          sink.close

          expect(kept(kind: op(:entry))).to eq [[op(:entry), 1, 6]]
          expect(rows.index([op(:entry), 1, 6])).to be < rows.index { |row| row.first == op(:call) }
        end

        it "leaves out the entry row of a tree with no rows left" do
          define_routes
          sink.write(op(:entry), [1, 6])
          call(1, 1)
          30.times { |step| call(2, step + 1) }
          sink.keep(segment)
          sink.close

          expect(kept(kind: op(:entry))).to be_empty
        end

        it "remembers the entry rows of the last eight trees it dropped them from" do
          define_routes
          (1..10).each { |tree| sink.write(op(:entry), [tree, 6]) }
          room.times { |n| call((n % 10) + 1, n + 1) }
          sink.keep(segment)
          sink.close

          expect(kept(kind: op(:entry)).map { |row| row[1] }.sort).to eq((3..10).to_a)
        end

        it "keeps the inner entry row of a tree whose first rows were dropped, after its entry row" do
          define_routes
          sink.write(op(:entry), [1, 5])
          sink.write(op(:inner_entry), [1, 6])
          30.times { |step| call(1, step + 1) }
          sink.keep(segment)
          sink.close

          expect(kept(kind: op(:inner_entry))).to eq [[op(:inner_entry), 1, 6]]
          expect(kept(kind: op(:dict))).to include([op(:dict), 6, strings.fetch(6)])
          expect(rows.index([op(:entry), 1, 5])).to be < rows.index([op(:inner_entry), 1, 6])
          expect(rows.index([op(:inner_entry), 1, 6])).to be < rows.index { |row| row.first == op(:call) }
        end

        it "leaves out the inner entry row of a tree with no rows left" do
          define_routes
          sink.write(op(:inner_entry), [1, 6])
          call(1, 1)
          30.times { |step| call(2, step + 1) }
          sink.keep(segment)
          sink.close

          expect(kept(kind: op(:inner_entry))).to be_empty
        end

        it "does not take a tree's inner entry row for one of its rows that are left" do
          define_routes
          sink.write(op(:entry), [1, 6])
          30.times { |step| call(2, step + 1) }
          sink.write(op(:inner_entry), [1, 6])
          sink.keep(segment)
          sink.close

          expect(kept(kind: op(:entry))).to be_empty
        end

        it "remembers the inner entry rows of the last eight trees too, and as many entry rows as without them" do
          define_routes
          (1..10).each do |tree|
            sink.write(op(:entry), [tree, 5])
            sink.write(op(:inner_entry), [tree, 6])
          end
          room.times { |n| call((n % 10) + 1, n + 1) }
          sink.keep(segment)
          sink.close

          expect(kept(kind: op(:entry)).map { |row| row[1] }.sort).to eq((3..10).to_a)
          expect(kept(kind: op(:inner_entry)).map { |row| row[1] }.sort).to eq((3..10).to_a)
        end

        it "starts the next request with no inner entry row remembered" do
          define_routes
          sink.write(op(:inner_entry), [1, 6])
          30.times { |step| call(1, step + 1) }
          sink.discard
          call(1, 31)
          sink.keep(segment)
          sink.close

          expect(kept(kind: op(:inner_entry))).to be_empty
        end

        it "starts the next request with nothing dropped and no entry row remembered" do
          define_routes
          sink.write(op(:entry), [1, 6])
          30.times { |step| call(1, step + 1) }
          sink.discard
          call(1, 31)
          sink.keep(segment)
          sink.close

          expect(kept(kind: op(:held)).first[1]).to eq 0
          expect(rows.drop(2).map(&:first) - [op(:dict), op(:path)]).to eq [op(:call)]
        end

        it "drops the newest rows while a kept request is still being written" do
          define_routes
          Testing.stall_writer(sink, 300)
          10.times { |step| call(1, step + 1) }
          sink.keep(segment(0))
          30.times { |step| call(2, step + 1) }
          sink.keep(segment(1))
          sink.close

          expect(kept(0, kind: op(:call)).map { |row| row[2] }).to eq((1..10).to_a)
          expect(kept(1, kind: op(:call)).map { |row| row[2] }).to eq((1..(room - 10)).to_a)
          expect(kept(1, kind: op(:held)).first[1]).to eq 30 - (room - 10)
        end
      end
    end
  end
end
