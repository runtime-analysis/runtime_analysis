# frozen_string_literal: true

require "runtime_analysis/native"
require "runtime_analysis/trace/recorder/paths"
require "json"
require "tmpdir"
require "timeout"

module RuntimeAnalysis
  module Native
    RSpec.describe CallSiteLogger, "holding each thread's rows until a request is kept" do
      let(:dir)  { Dir.mktmpdir("ra-hold") }
      let(:base) { File.join(dir, "queries.json") }
      let(:options) { {} }
      subject { described_class.new(base, hold: true, **options) }

      after do
        subject.finish!
        FileUtils.remove_entry(dir)
      end

      let(:route) { Struct.new(:id, :parent, :frame, :call_file, :call_line) }
      let(:outer) { route.new(1, nil, ["Foo", "outer", "app/foo.rb", 1, false], "app/main.rb", 9) }
      let(:inner) { route.new(2, outer, ["Bar", "inner", "app/bar.rb", 2, true], "app/foo.rb", 3) }

      def request(tree, calls: 2)
        calls.times do |index|
          subject.log_call(stack_uuid: tree, step: index + 1, path: inner, call_file: "app/foo.rb", call_line: 3)
        end
      end

      def segments(pid = Process.pid)
        Dir["#{base}.#{pid}.*.*"].sort_by { |file| file.split(".").last(2).map(&:to_i) }
      end

      def rows(file, kind: nil)
        lines = File.readlines(file).map { |line| JSON.parse(line) }
        kind ? lines.select { |row| row.first == kind } : lines
      end

      def trees(file) = rows(file, kind: op(:call)).map { |row| row[1] }.uniq

      describe "what it holds of the open request" do
        def steps(held) = held[:rows].each_slice(6).map { |row| row[1, 2] }

        it "is nothing on a thread that has recorded nothing" do
          expect(subject.held(1_000)).to be_nil
        end

        it "gives the open request's rows as integers, the stream's strings by id, and its segment's name" do
          request(7, calls: 2)
          held = subject.held(1_000)

          expect(steps(held)).to eq [[7, 1], [7, 2]]
          expect(held.except(:rows)).to eq(
            left_out: 0, segment: "queries.json.#{Process.pid}.1.0",
            ids: %w[Foo outer app/foo.rb app/main.rb Bar inner app/bar.rb].each_with_index.to_h
          )
        end

        it "leaves out the oldest rows when it is asked for fewer words than the request has, and counts them" do
          request(7, calls: 5)
          held = subject.held(12)

          expect([steps(held), held[:left_out]]).to eq [[[7, 4], [7, 5]], 3]
        end
      end

      describe "the largest request" do
        it "is nothing before a request has been recorded" do
          expect(subject.largest_request).to eq 0
        end

        it "is the bytes the largest request so far took in the ring, kept or discarded" do
          request(1, calls: 3)
          subject.discard_held
          request(2, calls: 10)
          subject.keep_held
          request(3, calls: 1)
          subject.discard_held

          expect(subject.largest_request).to eq 10 * 6 * 8
        end

        it "counts a request that is still open" do
          request(1, calls: 4)

          expect(subject.largest_request).to eq 4 * 6 * 8
        end

        it "takes in every thread's requests, and those of a thread that has gone" do
          Thread.new { request(1, calls: 7) }.join
          request(2, calls: 2)
          Thread.new { request(3, calls: 1) }.join

          expect(subject.largest_request).to eq 7 * 6 * 8
        end

        it "remembers the largest of the threads that have gone, in whatever order they went" do
          Thread.new { request(1, calls: 7) }.join
          Thread.new { request(2, calls: 1) }.join
          request(3, calls: 2)

          expect(subject.largest_request).to eq 7 * 6 * 8
        end

        it "is still there when the recording has finished" do
          request(1, calls: 5)
          subject.finish!

          expect(subject.largest_request).to eq 5 * 6 * 8
        end

        context "with a ring smaller than a request" do
          let(:options) { { ring: 64 * 1024 } }

          it "says what the request would have taken, which is more than the ring" do
            request(1, calls: 2_000)
            subject.keep_held
            subject.finish!

            expect(subject.largest_request).to eq 2_000 * 6 * 8
            expect(rows(segments.first, kind: op(:held)).first[1]).to eq 2_000 - (64 * 1024 / 48)
          end
        end
      end

      it "leaves nothing on disk for a request that is discarded" do
        request(1)
        subject.discard_held
        subject.finish!

        expect(Dir.children(dir)).to be_empty
      end

      it "writes a kept request as the thread's next segment" do
        request(1)
        subject.keep_held
        request(2)
        subject.discard_held
        request(3)
        subject.keep_held
        subject.finish!

        expect(segments.map { |file| file[/\d+\z/] }).to eq %w[0 1]
        expect(segments.map { |file| trees(file) }).to eq [[1], [3]]
      end

      it "defines in a kept segment what an earlier, discarded request first named" do
        request(1)
        subject.discard_held
        request(2)
        subject.keep_held
        subject.finish!

        defined = rows(segments.first, kind: op(:dict)).map(&:last)
        expect(defined).to match_array ["Foo", "outer", "app/foo.rb", "app/main.rb", "Bar", "inner", "app/bar.rb"]
        expect(rows(segments.first, kind: op(:path)).map { |row| row[1] }).to eq [1, 2]
      end

      it "says whether there was a request to keep" do
        nothing_recorded = subject.keep_held
        request(1)
        recorded = subject.keep_held
        nothing_since = subject.keep_held

        expect([nothing_recorded, recorded, nothing_since]).to eq [false, true, false]
      end

      it "uses no segment number for a request that recorded nothing" do
        subject.keep_held
        request(1)
        subject.keep_held
        subject.finish!

        expect(segments.map { |file| file[/\d+\z/] }).to eq %w[0]
      end

      it "takes the first segment number that is free, though a later one is used too" do
        [0, 1, 3].each { |taken| File.write("#{base}.#{Process.pid}.1.#{taken}", "earlier\n") }
        File.write("#{base}.#{Process.pid}.2.2", "another thread's\n")
        request(1)
        subject.keep_held
        request(2)
        subject.keep_held
        subject.finish!

        expect(trees("#{base}.#{Process.pid}.1.2")).to eq [1]
        expect(trees("#{base}.#{Process.pid}.1.4")).to eq [2]
      end

      it "passes over any count of segments an earlier recording left, on a stack as small as a fiber's" do
        1_500.times { |taken| File.write("#{base}.#{Process.pid}.1.#{taken}", "") }
        request(1)
        kept = Fiber.new { subject.keep_held }.resume
        subject.finish!

        expect(kept).to be true
        expect(trees("#{base}.#{Process.pid}.1.1500")).to eq [1]
      end

      it "passes over a segment number an earlier recording in this process has used" do
        taken = "#{base}.#{Process.pid}.1.0"
        File.write(taken, "an earlier request\n")
        request(1)
        subject.keep_held
        subject.finish!

        expect(File.read(taken)).to eq "an earlier request\n"
        expect(trees("#{base}.#{Process.pid}.1.1")).to eq [1]
      end

      it "opens no stream for a thread that only ends requests" do
        before = Native.stats[:streams]
        subject.discard_held
        subject.keep_held

        expect(Native.stats[:streams]).to eq before
      end

      it "holds each thread's requests apart" do
        ready = Queue.new
        release = Queue.new
        healthy = Thread.new do
          request(1)
          ready << true
          release.pop
          subject.discard_held
        end
        ready.pop
        request(2)
        subject.keep_held
        release << true
        healthy.join
        subject.finish!

        expect(segments.map { |file| trees(file) }).to eq [[2]]
      end

      context "with rotation asked for" do
        let(:options) { { rotation: RotationPolicy.new(max_trees: 1) } }

        it "does not roll, since a kept request is a segment already" do
          request(1)
          request(2)
          subject.keep_held
          subject.finish!

          expect(segments.map { |file| File.basename(file) }).to eq ["queries.json.#{Process.pid}.1.0"]
          expect(trees(segments.first)).to eq [1, 2]
        end
      end

      context "with a cap on what is retained" do
        let(:options) { { rotation: RotationPolicy.new(retain: 1) } }

        it "deletes the oldest kept segments over the cap each time a request is kept" do
          older = ["#{base}.1.1.0", "#{base}.1.1.1"].each { |file| File.write(file, "x" * 100) }
          request(1)
          subject.keep_held
          subject.finish!

          expect(older.map { |file| File.exist?(file) }).to eq [false, true]
          expect(segments.length).to eq 1
        end
      end

      context "when a request is larger than the ring" do
        let(:options) { { ring: 1024 } }

        it "keeps its last rows and says how many it lost" do
          request(1, calls: 30)
          subject.keep_held
          subject.finish!

          file = segments.first
          expect(rows(file, kind: op(:call)).last[2]).to eq 30
          expect(rows(file, kind: op(:call)).length).to be < 30
          expect(rows(file, kind: op(:held)).first[1]).to eq 30 - rows(file, kind: op(:call)).length
          expect(rows(file, kind: op(:path)).map { |row| row[1] }).to eq [1, 2]
        end
      end

      describe "a stream replaced after its sink was disabled" do
        it "holds as the first one did" do
          sinks = []
          allow(Sink).to receive(:hold).and_wrap_original do |hold, *args|
            hold.call(*args).tap { |sink| sinks << sink }
          end
          request(1)
          allow(sinks.first).to receive(:disabled?).and_return(true)
          request(2)
          subject.discard_held
          request(3)
          subject.keep_held
          subject.finish!

          expect(segments.map { |file| trees(file) }).to eq [[3]]
        end
      end

      describe "forking", :fork do
        it "keeps in the child only what the child recorded" do
          request(1)

          child = fork do
            request(2)
            subject.keep_held
            subject.finish!
            exit!(0)
          end
          Process.wait(child)
          subject.discard_held
          subject.finish!

          expect(segments).to be_empty
          expect(segments(child).map { |file| trees(file) }).to eq [[2]]
        end

        it "keeps nothing of its parent's in a child that ends the request it was forked in" do
          request(1)

          child = fork { exit!(subject.keep_held ? 1 : 0) }
          status = Timeout.timeout(5) { Process.wait2(child).last }
          subject.discard_held

          expect(status).to be_success
        end
      end
    end
  end
end
