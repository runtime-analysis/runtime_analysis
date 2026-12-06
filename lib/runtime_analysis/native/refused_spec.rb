# frozen_string_literal: true

require "runtime_analysis/native"
require "runtime_analysis/trace/novelty"
require "json"
require "tmpdir"
require "securerandom"
require "runtime_analysis"

module RuntimeAnalysis
  module Native
    RSpec.describe Sink, "when the system refuses memory or a thread", :extension do
      let(:dir) { Dir.mktmpdir("ra-refused") }
      let(:path) { File.join(dir, "refused.1.1.0") }
      let(:call) { [1, 1, 3, 4, 5] }

      after do
        %i[malloc calloc realloc thread].each { |kind| Testing.refuse(kind, 0) }
        FileUtils.remove_entry(dir)
      end

      def wait_until = 400.times { yield ? break : sleep(0.002) }

      def lines_of(file) = File.readlines(file).map { |line| JSON.parse(line) }

      def open_streams = Native.stats[:streams]

      def written_to(sink = described_class.open(path, 16))
        sink.define(0, "Widget")
        wait_until { File.size(path) > 6 }
        sink
      end

      describe "as a stream is opened" do
        { "the stream" => 1, "its ring" => 2 }.each do |what, nth|
          it "raises an error the recorder catches when there is no memory for #{what}, and opens the next" do
            before = open_streams
            Testing.refuse(:calloc, nth)

            expect { described_class.open(path, 16) }.to raise_error(Errors.out_of_memory, /no memory for a stream/)
            expect([open_streams, File.exist?(path)]).to eq [before, false]
            expect(written_to.close).to be true
          end
        end

        it "leaves a segment that was there before as it was when there is no memory for the stream" do
          File.write(path, "an earlier recording\n")
          Testing.refuse(:calloc, 1)

          expect { described_class.open(path, 16) }.to raise_error(Errors.out_of_memory)
          expect(File.read(path)).to eq "an earlier recording\n"
        end

        it "leaves no segment behind when its table of streams cannot grow" do
          Testing.refuse(:realloc, 1)
          opened = []
          paths = Array.new(4096) { |number| "#{path}.#{number}" }

          expect { paths.each { |each| opened << described_class.open(each, 2) } }.to raise_error(Errors.out_of_memory)
          opened.each(&:close)
          expect(paths.count { |each| File.exist?(each) }).to eq opened.size
        end

        it "raises an error the recorder catches when there is no thread to write it, and opens the next" do
          before = open_streams
          Testing.refuse(:thread, 1)

          expect { described_class.open(path, 16) }.to raise_error(RuntimeError, /could not start .* consumer thread/)
          expect([open_streams, File.exist?(path)]).to eq [before, false]
          expect(written_to.close).to be true
        end

        it "raises that error when its table of streams cannot grow, and leaves the streams it has as they were" do
          before = open_streams
          Testing.refuse(:realloc, 1)
          opened = []

          expect { 4096.times { opened << described_class.hold(2) } }.to raise_error(Errors.out_of_memory)
          expect(open_streams - before).to eq opened.size
          expect(opened.map(&:close)).to all(be true)
          expect(open_streams).to eq before
        end

        it "disables a stream whose writer has no memory for its buffer, which then drops what it is handed" do
          Testing.refuse(:malloc, 1)
          sink = described_class.open(path, 16)
          wait_until { sink.disabled? }

          expect(sink.disabled?).to be true
          expect { sink.write(op(:call), call) }.to change { sink.dropped }.by(1)
          expect(sink.close).to be true
        end
      end

      describe "on a stream that is writing" do
        it "drops and counts a string there is no memory to copy, and takes the next" do
          sink = written_to
          Testing.refuse(:malloc, 1)

          expect { sink.define(1, "Gadget") }.to change { sink.dropped }.by(1)
          sink.define(2, "Gizmo")
          sink.close
          expect(lines_of(path).drop(1)).to eq [[0, 0, "Widget"], [0, 2, "Gizmo"]]
        end

        it "drops and counts a roll there is no memory to name the next file for, and writes on where it was" do
          sink = written_to
          Testing.refuse(:malloc, 1)

          expect { sink.roll("#{path}.next") }.to change { sink.dropped }.by(1)
          sink.define(1, "Gadget")
          sink.close
          expect(File.exist?("#{path}.next")).to be false
          expect(lines_of(path).last).to eq [0, 1, "Gadget"]
        end
      end

      describe "on a stream that holds" do
        subject!(:sink) { described_class.hold(16) }

        let(:route) { [1, 0, 0, 0, 0, 0, 7, 0, 9] }

        after { sink.close }

        def request(tree = 1)
          sink.define(0, "Widget")
          sink.write(op(:path), route)
          sink.write(op(:call), [tree, 1, 1, 0, 5])
        end

        def kept(file = path)
          wait_until { File.exist?(file) }
          lines_of(file)
        end

        it "drops and counts a definition there is no memory to hold, and holds the next" do
          Testing.refuse(:calloc, 1)

          expect { sink.define(0, "Widget") }.to change { sink.dropped }.by(1)
          request
          sink.keep(path)
          expect(kept).to include([0, 0, "Widget"], [op(:call), 1, 1, 1, 0, 5])
        end

        { "the request it is to keep" => [:calloc, 1], "the segment's name" => [:malloc, 1],
          "the name it is written under first" => [:malloc, 2] }.each do |what, (kind, nth)|
          it "keeps nothing of a request when there is no memory for #{what}, and keeps the next" do
            request(1)
            sink.keep(path)
            kept
            request(2)
            Testing.refuse(kind, nth)
            refused = sink.keep("#{path}.refused")
            request(3)
            sink.keep("#{path}.next")

            expect(refused).to be false
            expect(kept("#{path}.next").select { |row| row.first == op(:call) }).to eq [[op(:call), 3, 1, 1, 0, 5]]
            expect(Dir.children(dir).grep(/0\.refused/)).to be_empty
          end
        end

        { "strings" => [2, [0, 5, "Unused"]],
          "routes" => [3, [6, 8, 0, 0, false, 0, 0, 7, 0, 9]] }.each do |what, (nth, unused)|
          it "writes every definition it has when there is no memory to note the #{what} a request names" do
            sink.define(5, "Unused")
            sink.write(op(:path), [8, 0, 0, 0, 0, 0, 7, 0, 9])
            request
            Testing.refuse(:calloc, nth)
            sink.keep(path)

            expect(kept).to include([op(:call), 1, 1, 1, 0, 5], [0, 0, "Widget"],
                                    [op(:path), *route.dup.fill(false, 3, 1)])
            expect(kept).to include(unused)
          end
        end
      end

      describe "the wrapper" do
        it "takes no note of a method it has no memory to keep one for, and raises nothing" do
          Testing.refuse(:realloc, 1)

          expect(Wrapper.register(2_000_000, true, 0, false, false)).to be_nil
          expect(Testing.refusing?(:realloc)).to be false
        end
      end

      describe "the hook that holds a stream's lock for a spec" do
        it "holds nothing when there is no memory for it" do
          sink = written_to
          Testing.refuse(:malloc, 1)

          expect([Testing.hold_lock(sink, 50), Testing.lock_held?]).to eq [nil, false]
          sink.close
        end

        it "holds nothing when there is no thread for it" do
          sink = written_to
          Testing.refuse(:thread, 1)

          expect([Testing.hold_lock(sink, 50), Testing.lock_held?]).to eq [nil, false]
          sink.close
        end
      end

      it "refuses to be asked for anything else" do
        expect { Testing.refuse(:mmap, 1) }.to raise_error(ArgumentError, /not asked for mmap/)
      end
    end

    RSpec.describe CallSiteLogger, "recording a program when the system refuses memory or a thread", :extension do
      around do |example|
        Dir.mktmpdir do |dir|
          @dir = File.realpath(dir)
          Failsafe.reset
          Failsafe.strict = false
          example.run
        ensure
          Failsafe.strict = true
          Failsafe.reset
        end
      end

      let(:recording) { File.join(@dir, "recording") }
      let(:logger) { described_class.new(nil, recording_dir: recording) }
      let(:host) do
        name = "RefusedHost#{SecureRandom.hex(6)}"
        File.write(File.join(@dir, "#{name.downcase}.rb"), <<~RUBY)
          class #{name}
            def double(number) = number * 2
            def down(levels) = levels.zero? ? 0 : down(levels - 1) + 1
          end
        RUBY
        load File.join(@dir, "#{name.downcase}.rb")
        Object.const_get(name).new
      end

      let(:inclusion) { Trace.configuration.tap { |config| config.included = [@dir] }.inclusion }

      before { Trace.start(logger:, inclusion:) }

      after do
        Trace.stop
        logger.finish!
        %i[calloc realloc thread].each { |kind| Testing.refuse(kind, 0) }
      end

      def calls_recorded
        logger.finish!
        Dir[File.join(recording, "*")].flat_map { |file| File.readlines(file) }.count { |line| line.start_with?("[7,") }
      end

      { "memory for its thread's stream" => :calloc, "a thread to write its stream" => :thread }.each do |what, kind|
        it "gives the program its answers when there is no #{what}, says so once and records the calls after" do
          host
          Testing.refuse(kind, 1)
          answers = nil

          expect { answers = Array.new(3) { |number| host.double(number) } }
            .to output(/an error inside the recorder was caught and the program carries on/).to_stderr
          expect(answers).to eq [0, 2, 4]
          expect([Failsafe.errors, calls_recorded]).to eq [1, 2]
        end
      end

      it "records a thread's later calls when there was no memory to replace its disabled stream" do
        allow(Sink).to receive(:open).and_wrap_original do |open, *args|
          open.call(*args).tap { |sink| allow(sink).to receive(:disabled?).and_return(true) }
        end
        host.double(0)
        allow(Sink).to receive(:open).and_call_original
        Testing.refuse(:calloc, 1)
        answers = nil

        expect { answers = [host.down(0), host.down(1), host.down(2)] }
          .to output(/an error inside the recorder was caught and the program carries on/).to_stderr
        expect(answers).to eq [0, 1, 2]
        expect([Failsafe.errors, calls_recorded]).to eq [1, 1 + 2 + 3]
      end

      def forty_deep_on_a_new_thread(*refusal)
        Thread.new do
          host.double(1)
          Testing.refuse(:realloc, *refusal)
          host.down(40)
        end.value
      end

      it "records every call of a tree the wrapper had no memory to go deeper for" do
        expect(forty_deep_on_a_new_thread(1)).to eq 40
        expect([Testing.refusing?(:realloc), Failsafe.errors, calls_recorded]).to eq [false, 0, 1 + 41]
      end

      it "gives the program its answer when Ruby is refused the memory after the wrapper, and says so" do
        answer = nil

        expect { answer = forty_deep_on_a_new_thread(1, 2) }
          .to output(/an error inside the recorder was caught/).to_stderr
        expect([answer, Failsafe.errors]).to eq [40, 1]
        expect(calls_recorded).to be > 30
      end
    end
  end

  module Trace
    RSpec.describe Novelty, "remembering the routes it has met when the system refuses memory", :extension do
      after { Native.testing.refuse(:calloc, 0) }

      it "keeps every call of a route it has no memory to remember, and remembers it once it has" do
        gate = described_class.new
        Native.testing.refuse(:calloc, 1)

        expect(Array.new(3) { gate.record?(7) }).to eq [true, true, false]
      end

      it "goes on skipping the routes it remembers while it has no memory for a new one" do
        gate = described_class.new
        (1..512).each { |route| gate.record?(route) }
        Native.testing.refuse(:calloc, 1, 2)

        expect([1, 600, 1, 600].map { |route| gate.record?(route) }).to eq [false, true, false, true]
      end
    end

    RSpec.describe State, "when the system refuses memory for a deeper tree", :extension do
      after { Native.testing.refuse(:realloc, 0) }

      { "the routes down to a call" => 1, "the calls into gems on the way" => 2 }.each do |what, nth|
        it "refuses the call with an error the recorder catches when there is none for #{what}, and takes the next" do
          state = described_class.new
          32.times { |call| state.enter(call) }
          before = [state.depth, state.path_hash]
          Native.testing.refuse(:realloc, nth)

          expect { state.enter(32) }.to raise_error(Errors.out_of_memory, /no memory for a deeper tree/)
          expect([state.depth, state.path_hash]).to eq before
          expect(state.enter(32).last).to eq 33
        end
      end

      it "refuses the same way a call entered from a hook in the method's own body" do
        refused = Thread.new do
          described_class.current.enter(:root)
          31.times { |call| Native.wrapper.skip_enter_current(call, Object.new) }
          Native.testing.refuse(:realloc, 1)
          Native.wrapper.skip_enter_current(32, Object.new)
        rescue Errors.out_of_memory => e
          e
        end

        expect(refused.value).to be_a(Errors.out_of_memory)
      end
    end
  end
end
