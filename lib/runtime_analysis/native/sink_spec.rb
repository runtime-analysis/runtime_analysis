# frozen_string_literal: true

require "runtime_analysis/native"
require "json"
require "tmpdir"
require "timeout"
require "English"

module RuntimeAnalysis
  module Native
    RSpec.describe Sink do
      let(:dir) { Dir.mktmpdir("ra-sink") }

      after { FileUtils.remove_entry(dir) }

      describe "backpressure and drops" do
        it "rejects a negative ring capacity rather than wrapping to a huge allocation" do
          expect { Sink.open(File.join(dir, "bad.json"), -1) }.to raise_error(ArgumentError)
        end

        it "reports zero drops under normal load" do
          sink = Sink.open(File.join(dir, "ok.json"), 4096)
          10.times { |i| sink.write(op(:call), Array.new(5, i)) }
          expect(sink.dropped).to eq 0
          sink.close
        end

        it "starts out enabled" do
          sink = Sink.open(File.join(dir, "live.json"), 16)
          expect(sink.disabled?).to be false
          sink.close
        end

        it "drops instead of blocking when the ring stays full", :stress do
          sink = Sink.open(File.join(dir, "flood.json"), 2)
          100_000.times { |i| sink.write(op(:call), Array.new(5, i)) }
          expect(sink.dropped).to be_positive
          sink.close
        end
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

      def wait_until = 400.times { yield ? break : sleep(0.002) }

      def lines_of(path) = File.readlines(path).map { |line| JSON.parse(line) }

      describe "a sink handed something it cannot take" do
        let(:path) { File.join(dir, "strict.json") }
        let(:sink) { Sink.open(path, 16) }

        after { sink.close }

        it "refuses a row of a kind there is none of" do
          expect { sink.write(99, []) }.to raise_error(ArgumentError, /no row of kind 99/)
        end

        it "refuses a row with fewer fields than its kind has" do
          expect { sink.write(op(:call), [1, 2]) }
            .to raise_error(ArgumentError, /call must have at least 5 fields/)
        end

        it "refuses a call that says it has arguments and stops before their count" do
          expect { sink.write(op(:call), [1, 2, 3, 4, 5, 2]) }
            .to raise_error(ArgumentError, /call with arguments must have at least 7 fields/)
        end

        it "refuses a tier 3 call with no receiver" do
          expect { sink.write(op(:call), [1, 2, 3, 4, 5, 3, 0]) }
            .to raise_error(ArgumentError, /tier 3 call must have at least 8 fields/)
        end

        it "takes a call whose arguments are a count and nothing stored" do
          sink.write(op(:call), [1, 2, 3, 4, 5, 2, 4])
          sink.write(op(:call), [1, 3, 3, 4, 5, 3, 4, 99])
          sink.close

          expect(lines_of(path).drop(1)).to eq [[7, 1, 2, 3, 4, 5, 2, 4], [7, 1, 3, 3, 4, 5, 3, 4, 99]]
        end

        it "refuses a row once it is closed" do
          sink.close

          expect { sink.write(op(:call), [1, 2, 3, 4, 5]) }.to raise_error(RuntimeError, /sink is closed/)
          expect(sink.close).to be false
        end

        it "does not write into the stream that took a closed one's place" do
          sink.close
          heir = Sink.open(File.join(dir, "heir.json"), 16)

          expect(heir.handle).to eq sink.handle
          expect { sink.define(0, "stray") }.to raise_error(RuntimeError, /sink is closed/)
          heir.close
          expect(lines_of(File.join(dir, "heir.json"))).to eq [[9, FORMAT_VERSION]]
        end

        it "raises the system's error for a file it cannot open" do
          expect { Sink.open("/ra-no-such-dir/segment", 16) }.to raise_error(Errors.missing_file)
        end

        it "stores the first MAX_ARGS classes of a call handed more" do
          sink.write(op(:call), [1, 2, 3, 4, 5, 2, 20, *(100...120)])
          sink.close

          expect(lines_of(path).last).to eq [op(:call), 1, 2, 3, 4, 5, 2, 20, *(100...116)]
        end
      end

      it "opens a ring of the usual size when it is asked for none" do
        sink = Sink.open(File.join(dir, "usual.json"))
        sink.define(0, "Widget")
        sink.close

        expect(lines_of(File.join(dir, "usual.json")).last).to eq [0, 0, "Widget"]
      end

      it "keeps more streams open at once than its table starts with room for" do
        paths = Array.new(20) { |i| File.join(dir, "crowd#{i}.json") }
        before = Native.stats[:streams]
        sinks = paths.map { |path| Sink.open(path, 2) }
        sinks.each_with_index { |sink, i| sink.define(i, "stream #{i}") }
        open = Native.stats[:streams] - before
        sinks.each(&:close)

        expect(open).to eq 20
        expect(paths.map { |path| lines_of(path).last }).to eq(Array.new(20) { |i| [0, i, "stream #{i}"] })
      end

      describe "a burst larger than the writer takes at once" do
        it "is written whole and in order" do
          path = File.join(dir, "burst.json")
          sink = Sink.open(path, 2048)
          Testing.stall_writer(sink, 30)
          20_000.times { |step| sink.write(op(:call), [1, step, 3, 4, 5]) }
          dropped = sink.dropped
          wait_until { Testing.ring_head(sink).zero? }
          sink.close

          expect(dropped).to eq 0
          expect(lines_of(path).drop(1).map { |row| row[2] }).to eq((0...20_000).to_a)
        end
      end

      describe "a file that stops taking what is written" do
        let(:path) { File.join(dir, "gone") }

        def sink_nobody_reads
          File.mkfifo(path)
          reader = File.open(path, Platform.reading_without_waiting)
          Sink.open(path, 16)
        ensure
          reader&.close
        end

        it "counts the file once, says so once, and leaves the stream taking rows" do
          before = Native.stats[:write_errors]
          sink = nil
          said = stderr_during do
            sink = sink_nobody_reads
            wait_until do
              sink.define(0, "Widget")
              Native.stats[:write_errors] > before
            end
            10.times { |id| sink.define(id, "Widget") }
            sink.close
          end

          expect(Native.stats[:write_errors] - before).to eq 1
          expect(said.lines.grep(/write error on output segment/))
            .to eq ["runtime_analysis native: write error on output segment: #{Errors.reader_gone.new.message}\n"]
          expect(sink.close).to be false
        end
      end

      aborts = Testing.aborts_on_invariant? && "this build aborts on an invariant"

      describe "a row that makes no sense", skip: aborts do
        let(:path) { File.join(dir, "broken.json") }
        let(:sink) { Sink.open(path, 16) }
        let(:no_such_tier) { [1, 1, 3, 4, 5, 5, 0] }

        after { sink.close }

        it "disables its stream, which says why once and drops what it is handed from then on" do
          before = Native.stats[:disabled]
          said = stderr_during do
            2.times { sink.write(op(:call), no_such_tier) }
            wait_until { sink.disabled? }
          end

          expect(sink.disabled?).to be true
          expect(Native.stats[:disabled] - before).to eq 1
          expect(said.lines.grep(/invariant failed/).size).to eq 1
          expect { sink.write(op(:call), [1, 2, 3, 4, 5]) }.to change { sink.dropped }.by(1)
        end

        it "leaves the rows already written where they are" do
          sink.define(0, "Widget")
          wait_until { File.size(path) > 6 }
          stderr_during do
            sink.write(op(:call), no_such_tier)
            wait_until { sink.disabled? }
          end
          sink.close

          expect(lines_of(path)).to eq [[9, FORMAT_VERSION], [0, 0, "Widget"]]
        end

        it "writes the rows of its batch that came before it" do
          Testing.stall_writer(sink, 50)
          sink.write(op(:call), [1, 1, 3, 4, 5])
          stderr_during do
            sink.write(op(:call), [1, 2, 3, 4, 5])
            sink.write(op(:call), no_such_tier)
            wait_until { sink.disabled? }
          end
          sink.close

          expect(lines_of(path).drop(1).map { |row| row[1, 2] }).to eq [[1, 1], [1, 2]]
        end

        it "is a dictionary entry with no id, too" do
          stderr_during do
            sink.define(-1, "Widget")
            wait_until { sink.disabled? }
          end

          expect(sink.disabled?).to be true
        end
      end

      describe "stats aggregation" do
        it "sums dropped across live sinks and carries a closed sink's drops into the total" do
          base = Native.stats[:dropped]
          base_streams = Native.stats[:streams]
          a = Sink.open(File.join(dir, "a.json"), 2)
          b = Sink.open(File.join(dir, "b.json"), 4096)
          expect(Native.stats[:streams]).to eq(base_streams + 2)

          20_000.times { |i| a.write(op(:call), Array.new(5, i)) }
          a_drops = a.dropped
          expect(a_drops).to be_positive
          expect(Native.stats[:dropped]).to eq(base + a_drops)

          a.close
          expect(Native.stats[:dropped]).to eq(base + a_drops)
          expect(Native.stats[:streams]).to eq(base_streams + 1)
          b.close
          expect(Native.stats[:streams]).to eq(base_streams)
        end

        it "reads stats concurrently with many producers without deadlocking or corrupting the total" do
          base = Native.stats[:dropped]
          sinks = Array.new(4) { |i| Sink.open(File.join(dir, "s#{i}.json"), 4) }
          reader_saw_garbage = false

          reader = Thread.new do
            1_000.times do
              s = Native.stats
              reader_saw_garbage = true if s[:dropped].negative? || s[:streams].negative?
            end
          end
          producers = sinks.map do |sink|
            Thread.new { 10_000.times { |i| sink.write(op(:call), Array.new(5, i)) } }
          end
          producers.each(&:join)
          reader.join

          expect(reader_saw_garbage).to be false
          expect(Native.stats[:dropped]).to eq(base + sinks.sum(&:dropped))
          sinks.each(&:close)
        end
      end

      describe "wait-free producer" do
        it "drops instead of blocking while the ring mutex is held" do
          sink = Sink.open(File.join(dir, "held.json"), 4096)
          Testing.hold_lock(sink, 5_000)
          base = sink.dropped

          300.times { |i| sink.write(op(:call), Array.new(5, i)) }
          back_while_held = Testing.lock_held?
          Testing.release_lock

          expect([back_while_held, sink.dropped - base]).to eq [true, 300]
          sink.close
        end

        it "lets a spec let go of a lock that nothing holds" do
          expect(Testing.release_lock).to be_nil
          expect(Testing.lock_held?).to be false
        end
      end

      describe "a producer told to wait for the ring" do
        after { Testing.patient = false }

        it "writes the row once the lock is free, and drops none" do
          path = File.join(dir, "patient.json")
          sink = Sink.open(path, 16)
          Testing.patient = true
          Testing.hold_lock(sink, 5)
          sink.write(op(:call), [1, 2, 3, 4, 5])
          dropped = sink.dropped
          Testing.release_lock
          sink.close

          expect(dropped).to eq 0
          expect(lines_of(path).last).to eq [op(:call), 1, 2, 3, 4, 5]
        end
      end

      describe "graceful under a stalled or failing stderr" do
        def run_child(script, *args, timeout:)
          pid = Process.spawn(RbConfig.ruby, *TestingBuild.load_path, "-e", script, *args)
          Timeout.timeout(timeout) { Process.waitpid(pid) }
          $CHILD_STATUS
        rescue Errors.timed_out
          Process.kill("KILL", pid)
          Process.waitpid(pid)
          nil
        end

        it "reports at most one diagnostic to stderr per sink, however many faults it hits" do
          errfile = File.join(dir, "diag.err")
          script = <<~RUBY
            require "runtime_analysis/native"
            target_dir, err = ARGV
            $stderr.reopen(err, "w")
            h = RuntimeAnalysis::Native::Sink.open(File.join(target_dir, "ok.json"), 64)
            50.times { |i| h.roll("/ra-no-such-dir-\#{i}/seg") }
            h.close
            $stderr.flush
          RUBY
          status = run_child(script, dir, errfile, timeout: 20)
          expect(status).to be_success
          lines = File.exist?(errfile) ? File.readlines(errfile).grep(/runtime_analysis native/) : []
          expect(lines.size).to be <= 1
        end

        it "never wedges the host when stderr is a stalled pipe" do
          script = <<~RUBY
            require "runtime_analysis/native"
            require "fcntl"
            target_dir = ARGV[0]
            r, w = IO.pipe
            filler = Thread.new { buf = "x" * 8192; loop { w.write(buf) } } # fill the pipe, then block
            Thread.pass until filler.stop?                                  # which it does once it is full
            $stderr.reopen(w)
            # Ruby opens its pipes O_NONBLOCK; clear it so fd 2 is a genuinely blocking pipe, exactly
            # like the terminal/Foreman stderr a real host writes to.
            flags = $stderr.fcntl(Fcntl::F_GETFL)
            $stderr.fcntl(Fcntl::F_SETFL, flags & ~Fcntl::O_NONBLOCK)
            h = RuntimeAnalysis::Native::Sink.open(File.join(target_dir, "ok.json"), 64)
            5.times { |i| h.roll("/ra-no-such-dir-\#{i}/seg") }
            h.close                       # joins the consumer; must not hang
            $stderr.reopen("/dev/null", "w")                       # restore before the at-exit flush
            exit 0
          RUBY
          status = run_child(script, dir, timeout: 20)
          expect(status).not_to be_nil, "the host wedged on a stalled stderr"
          expect(status).to be_success
        end
      end

      it "names the kind of each held row, and where a row's length sits in its first word" do
        expect(described_class.rows).to eq(call: 1, return: 3, kwargs: 4, unwind: 5, entry: 6, tail: 0x100, shift: 16)
      end

      describe "a ring of compact rows" do
        let(:sink) { Sink.open(File.join(dir, "compact.json"), 16) }

        after { sink.close }

        def hold_the_drain
          Testing.stall_writer(sink, 5_000)
          sink.write(op(:call), [1, 1, 1, 1, 1])
        end

        it "takes a call with no arguments in six words, so 170 of them fit where two slots did" do
          hold_the_drain
          169.times { |step| sink.write(op(:call), [1, step + 2, 3, 4, 5]) }
          fitted = sink.dropped
          81.times { |step| sink.write(op(:call), [1, step + 171, 3, 4, 5]) }

          expect(fitted).to eq 0
          expect(sink.dropped).to eq 81
        end

        it "takes more for a call with arguments, and only what the arguments need" do
          hold_the_drain
          wide = [1, 2, 3, 4, 5, 3, 16, 99, *Array.new(16) { |i| [i, 1000 + i] }.flatten]
          narrow = [1, 2, 3, 4, 5]
          30.times { sink.write(op(:call), wide) }
          after_wide = sink.dropped

          expect(after_wide).to eq 30 - ((1024 - 6) / 42)
          expect { sink.write(op(:call), narrow) }.not_to(change { sink.dropped })
          expect { sink.write(op(:call), narrow) }.to change { sink.dropped }.by(1)
        end

        it "writes every row that fitted, whole, once the drain thread runs" do
          hold_the_drain
          wide = [1, 2, 3, 4, 5, 3, 2, 99, 7, 1000, 8, 1001]
          100.times { |step| sink.write(op(:call), step.even? ? [1, step, 3, 4, 5] : wide) }
          sink.close
          calls = File.readlines(File.join(dir, "compact.json")).map { |line| JSON.parse(line) }.drop(1)

          expect(Native.stats[:dropped]).to be >= 0
          expect(calls.size).to eq 101
          expect(calls[2]).to eq [7, 1, 2, 3, 4, 5, 3, 2, 99, 7, 1000, 8, 1001]
          expect(calls[3]).to eq [7, 1, 2, 3, 4, 5]
        end
      end

      describe "a ring that has been emptied" do
        let(:path) { File.join(dir, "emptied.json") }
        let(:sink) { Sink.open(path, 16) }

        after { sink.close }

        def written = File.exist?(path) ? File.foreach(path).count - 1 : 0

        it "starts again from its first word, so a thread that never falls behind touches only the start" do
          100.times { |step| sink.write(op(:call), [1, step, 3, 4, 5]) }
          200.times { written == 100 ? break : sleep(0.005) }

          expect(written).to eq 100
          expect(Testing.ring_head(sink)).to eq 0
        end
      end

      describe "the format a segment is written in" do
        let(:path) { File.join(dir, "marked.json") }

        def first_row(file) = JSON.parse(File.open(file, &:readline))

        it "is the first row of the file, ahead of anything the segment defines" do
          sink = Sink.open(path, 16)
          sink.define(0, "Widget")
          sink.close

          written = File.readlines(path).map { |line| JSON.parse(line) }

          expect(written).to eq [[9, FORMAT_VERSION], [0, 0, "Widget"]]
        end

        it "is the first row of the segment a roll opens too" do
          sink = Sink.open(path, 16)
          sink.roll("#{path}.next")
          sink.define(0, "Widget")
          sink.close

          expect(first_row("#{path}.next")).to eq [9, FORMAT_VERSION]
          expect(File.readlines("#{path}.next").size).to eq 2
        end

        it "counts toward the size a segment is rotated by" do
          sink = Sink.open(path, 16)
          sink.roll("#{path}.next")
          sink.write(op(:call), [1, 2, 3, 4, 5])
          200.times { File.size?("#{path}.next").to_i > 6 ? break : sleep(0.005) }

          expect(sink.bytes_written).to eq File.size("#{path}.next")
        ensure
          sink.close
        end
      end

      describe "flush on idle" do
        it "writes buffered records to disk once the consumer catches up, before close" do
          path = File.join(dir, "idle.json")
          sink = Sink.open(path, 64)
          5.times { |i| sink.write(op(:call), Array.new(5, i)) }

          100.times do
            break if File.exist?(path) && File.size(path).positive?

            sleep 0.005
          end
          expect(File.size(path)).to be_positive
        ensure
          sink.close
        end
      end
    end
  end
end
