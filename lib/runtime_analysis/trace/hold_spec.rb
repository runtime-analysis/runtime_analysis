# frozen_string_literal: true

require "runtime_analysis/trace"
require "runtime_analysis/query"
require "tmpdir"
require "securerandom"

module RuntimeAnalysis
  module Trace
    RSpec.describe Hold, mutant_expression: "RuntimeAnalysis::Trace::Hold*" do
      let(:logger) do
        Class.new do
          attr_reader :ended

          def initialize = @ended = []
          def keep_held = @ended << :kept
          def discard_held = @ended << :discarded
        end.new
      end
      let(:signal) { :raise }
      let(:tree) { Object.new }
      let(:boom) { RuntimeError.new("boom") }
      subject(:hold) { described_class.new(logger: logger, signal: signal) }

      it "refuses a signal it does not know" do
        expect { described_class.new(logger: logger, signal: :maybe) }
          .to raise_error(ArgumentError, "error_signal must be one of :raise, :tracker, not :maybe")
      end

      it "gives the tracer the entries a host opens and reports a request through" do
        expect(described_class.requests.public_instance_methods).to include(:request, :keep_request, :reported)
        expect(Trace.singleton_class).to include(described_class.requests)
      end

      describe "an object an exception unwound through" do
        it "is kept from the collector until the request ends" do
          held = Object.new
          inside = hold.request do
            hold.keep_alive(held, boom)
            hold.alive
          end

          expect(inside).to eq [held]
          expect(hold.alive).to eq []
        end

        it "is one of the first thirty-two the error unwound through, which are those nearest where it was raised" do
          kept = hold.request do
            40.times { |number| hold.keep_alive(number, boom) }
            hold.alive
          end

          expect(kept).to eq((0..31).to_a)
        end

        it "is kept once when the error unwinds through it call after call" do
          again = Object.new
          kept = hold.request do
            3.times { hold.keep_alive(again, boom) }
            hold.keep_alive(:outer, boom)
            hold.alive
          end

          expect(kept).to eq [again, :outer]
        end

        it "gives way to what a later error unwinds through, unless that error was raised because of this one" do
          wrapper = begin
            begin
              raise boom
            rescue RuntimeError
              raise ArgumentError, "wrapped"
            end
          rescue ArgumentError => e
            e
          end
          kept = hold.request do
            hold.keep_alive(:first, KeyError.new("another"))
            hold.keep_alive(:inner, boom)
            hold.keep_alive(:outer, wrapper)
            hold.alive
          end

          expect(kept).to eq %i[inner outer]
        end

        it "gives way to a later error raised because of some other one" do
          wrapper = begin
            begin
              raise boom
            rescue RuntimeError
              raise ArgumentError, "wrapped"
            end
          rescue ArgumentError => e
            e
          end
          kept = hold.request do
            hold.keep_alive(:first, KeyError.new("another"))
            hold.keep_alive(:second, wrapper)
            hold.alive
          end

          expect(kept).to eq [:second]
        end

        it "is let go when the request fails, and is not kept between requests" do
          begin
            hold.request do
              hold.keep_alive(Object.new, boom)
              raise boom
            end
          rescue RuntimeError
            nil
          end
          hold.keep_alive(Object.new, boom)

          expect(hold.alive).to eq []
        end
      end

      describe "what the frame that called a method on nil held" do
        let(:held) { Object.new }
        let(:frames) do
          Class.new do
            def called_on_nil(record, missing) = record && missing.upcase
            def raised_otherwise(record) = raise(ArgumentError, record.to_s)
            def missing_otherwise(record) = record.upcase
          end.new
        end

        def raised_in(frame, *values)
          frames.public_send(frame, *values)
        rescue StandardError => e
          e
        end

        it "is kept from the collector until the request ends, with what the error then unwinds through" do
          kept = hold.request do
            hold.keep_alive(:outer, raised_in(:called_on_nil, held, nil))
            hold.alive
          end

          expect(kept).to eq [held, nil, :outer]
          expect(hold.alive).to eq []
        end

        it "is kept in a call tree outside any request" do
          hold.tree_began(tree)
          raised_in(:called_on_nil, held, nil)
          kept = hold.alive
          hold.tree_ended(tree, nil)

          expect(kept).to eq [held, nil]
        end

        it "is not kept for an error that was not a method called on nil" do
          kept = hold.request do
            raised_in(:raised_otherwise, held)
            raised_in(:missing_otherwise, held)
            hold.alive
          end

          expect(kept).to eq []
        end

        it "is listened for on the request's own thread, and not once the request ends" do
          points = []
          allow(TracePoint).to receive(:new).and_wrap_original do |made, *on, &heard|
            made.call(*on, &heard).tap { points << _1 }
          end
          kept = hold.request do
            Thread.new { raised_in(:called_on_nil, held, nil) }.join
            hold.alive
          end

          expect(kept).to eq []
          expect(points.map(&:enabled?)).to eq [false]
        end
      end

      describe "a call tree outside any request" do
        it "is discarded when it ends well" do
          hold.tree_began(tree)
          hold.tree_ended(tree, nil)

          expect(logger.ended).to eq [:discarded]
        end

        it "is kept when an exception leaves its root" do
          hold.tree_began(tree)
          hold.tree_ended(tree, boom)

          expect(logger.ended).to eq [:kept]
        end

        it "takes in a tree another fiber runs meanwhile, and ends with its own" do
          other = Object.new
          hold.tree_began(tree)
          hold.tree_began(other)
          hold.tree_ended(other, nil)
          expect(logger.ended).to be_empty

          hold.tree_ended(tree, nil)
          expect(logger.ended).to eq [:discarded]
        end

        it "is kept when a tree it took in raised" do
          other = Object.new
          hold.tree_began(tree)
          hold.tree_began(other)
          hold.tree_ended(other, boom)
          hold.tree_ended(tree, nil)

          expect(logger.ended).to eq [:kept]
        end

        it "leaves the next tree a clean start" do
          hold.tree_began(tree)
          hold.tree_ended(tree, boom)
          hold.tree_began(tree)
          hold.tree_ended(tree, nil)

          expect(logger.ended).to eq %i[kept discarded]
        end
      end

      it "says whether this thread is in a request, opened by #request or by a tree" do
        seen = [hold.open?, hold.request { hold.open? }, hold.open?]
        hold.tree_began(tree)
        seen << hold.open?
        hold.tree_ended(tree, nil)

        expect([*seen, hold.open?]).to eq [false, true, false, true, false]
      end

      it "takes a #request made inside a tree as part of the tree's, and the next one as its own" do
        hold.tree_began(tree)
        hold.request { nil }
        inside = logger.ended.dup
        hold.tree_ended(tree, nil)
        hold.request { nil }

        expect([inside, logger.ended]).to eq [[], %i[discarded discarded]]
      end

      describe "#request" do
        it "returns what the block returns and discards a healthy request once" do
          result = hold.request do
            2.times do
              hold.tree_began(tree)
              hold.tree_ended(tree, nil)
            end
            :done
          end

          expect(result).to eq :done
          expect(logger.ended).to eq [:discarded]
        end

        it "keeps the whole request when one of its trees raised and was rescued above it" do
          hold.request do
            hold.tree_began(tree)
            hold.tree_ended(tree, boom)
            hold.tree_began(tree)
            hold.tree_ended(tree, nil)
          end

          expect(logger.ended).to eq [:kept]
        end

        it "keeps a request that raises out of the block, and lets the exception through" do
          expect { hold.request { raise boom } }.to raise_error(boom)
          expect(logger.ended).to eq [:kept]
        end

        it "discards a request a throw leaves, which is not a failure" do
          expect(catch(:halt) { hold.request { throw :halt, :thrown } }).to eq :thrown
          expect(logger.ended).to eq [:discarded]
        end

        it "discards a request a throw leaves while an earlier exception is being handled" do
          begin
            raise boom
          rescue StandardError
            catch(:halt) { hold.request { throw :halt } }
          end

          expect(logger.ended).to eq [:discarded]
        end

        it "ends with the outermost of nested requests" do
          hold.request do
            hold.request { nil }
            expect(logger.ended).to be_empty
          end

          expect(logger.ended).to eq [:discarded]
        end

        it "belongs to the tree it was opened inside, and ends with that" do
          hold.tree_began(tree)
          hold.request { nil }
          expect(logger.ended).to be_empty

          hold.tree_ended(tree, nil)
          expect(logger.ended).to eq [:discarded]
        end

        it "waits for every request that overlaps it on the thread" do
          second = Fiber.new do
            hold.request { Fiber.yield }
          end
          hold.request { second.resume }
          expect(logger.ended).to be_empty

          second.resume
          expect(logger.ended).to eq [:discarded]
        end

        it "is a request of its own on each thread" do
          entered = Queue.new
          leave = Queue.new
          failing = Thread.new do
            hold.request do
              entered << true
              leave.pop
              raise boom
            end
          rescue RuntimeError
            nil
          end
          hold.request do
            entered.pop
            leave << true
            failing.join
          end

          expect(logger.ended).to eq %i[kept discarded]
        end
      end

      describe "#reported" do
        let(:signal) { :tracker }
        let(:outside) do
          "runtime_analysis: RuntimeAnalysis.reported was called with no request open, so nothing was kept " \
            "and no nil could be traced. Either the error was reported outside any request, or a job " \
            "runner needs RuntimeAnalysis.job around each job, for which Sidekiq has the " \
            "runtime_analysis-sidekiq gem: " \
            "https://www.runtimeanalyz.ing/configuration#errors-only-recording. Later ones are counted in " \
            "RuntimeAnalysis.stats[:reported_outside_request] and not reported.\n"
        end

        it "keeps the request it is called in, and counts nothing against it" do
          hold.request { hold.reported(false) }

          expect(logger.ended).to eq [:kept]
          expect(hold.unplaced).to eq 0
        end

        it "counts a report that came with no request open and nothing kept for its error" do
          2.times { hold.reported(false) }

          expect(hold.unplaced).to eq 2
          expect(logger.ended).to be_empty
        end

        it "counts nothing for a report of an error whose job was kept as it ended" do
          hold.reported(true)

          expect(hold.unplaced).to eq 0
        end

        it "says nothing on stderr of a report outside a request, when nobody configured it" do
          expect { hold.reported(false) }.not_to output.to_stderr
        end

        context "when an app configured it" do
          subject(:hold) { described_class.new(logger: logger, signal: signal, warn_untold: true) }

          it "says once on stderr that a report came with no request open" do
            expect { 2.times { hold.reported(false) } }.to output(outside).to_stderr
          end

          it "says nothing of a report inside a request, or of one whose job was kept" do
            said = lambda do
              hold.request { hold.reported(false) }
              hold.reported(true)
            end

            expect(&said).not_to output.to_stderr
          end

          it "takes a report outside a request for the tracker telling it, all the same" do
            expect { hold.reported(false) }.to output.to_stderr

            expect { expect { hold.request { raise boom } }.to raise_error(boom) }.not_to output.to_stderr
          end
        end
      end

      describe "#failed" do
        it "is not the tracker telling it of an error: a job kept as it failed leaves the warning to be given" do
          warned = described_class.new(logger: logger, signal: :tracker, warn_untold: true)
          warned.request { warned.failed }

          expect { expect { warned.request { raise boom } }.to raise_error(boom) }
            .to output(/error_signal is :tracker/).to_stderr
        end

        it "keeps the request it is called in" do
          hold.request { hold.failed }

          expect(logger.ended).to eq [:kept]
        end

        it "keeps the tree it is called in" do
          hold.tree_began(tree)
          hold.failed
          hold.tree_ended(tree, nil)

          expect(logger.ended).to eq [:kept]
        end

        it "says nothing of the next request when called between two" do
          hold.failed
          hold.request { nil }

          expect(logger.ended).to eq [:discarded]
        end
      end

      context "when the error tracker is the signal" do
        let(:signal) { :tracker }

        it "discards a request that raised and that the tracker was not told of" do
          expect { hold.request { raise boom } }.to raise_error(boom)
          hold.tree_began(tree)
          hold.tree_ended(tree, boom)

          expect(logger.ended).to eq %i[discarded discarded]
        end

        it "keeps the request the tracker was told of" do
          hold.request { hold.failed }

          expect(logger.ended).to eq [:kept]
        end

        it "discards the request after one the tracker was told of" do
          hold.request { hold.failed }
          hold.request { :served }

          expect(logger.ended).to eq %i[kept discarded]
        end

        it "says nothing on stderr of a request that raised, when nobody configured it" do
          expect { expect { hold.request { raise boom } }.to raise_error(boom) }.not_to output.to_stderr
        end

        context "when an app configured it, and is to be warned of a tracker that never tells it" do
          subject(:hold) { described_class.new(logger: logger, signal: signal, warn_untold: true) }

          def fail_unreported
            hold.request { raise boom }
          rescue RuntimeError
            nil
          end

          it "says once on stderr that an exception left a request and nothing was kept" do
            expect { 2.times { fail_unreported } }.to output(
              "runtime_analysis: error_signal is :tracker, and an exception left a request before anything " \
              "called RuntimeAnalysis.reported. If your tracker ignored that error, nothing is wrong. If it " \
              "reported it, no failed request is being kept: " \
              "https://www.runtimeanalyz.ing/configuration#your-error-tracker\n"
            ).to_stderr
            expect(logger.ended).to eq %i[discarded discarded]
          end

          it "says it of a tree that raised inside a request that went on" do
            said = lambda do
              hold.request do
                hold.tree_began(tree)
                hold.tree_ended(tree, boom)
              end
            end

            expect(&said).to output(/error_signal is :tracker/).to_stderr
          end

          it "says nothing of a request that ended well" do
            expect { hold.request { :served } }.not_to output.to_stderr
          end

          it "says nothing of a request that raised and was reported" do
            reported = lambda do
              hold.request do
                hold.reported(false)
                raise boom
              end
            rescue RuntimeError
              nil
            end

            expect(&reported).not_to output.to_stderr
            expect(logger.ended).to eq [:kept]
          end

          it "says nothing once the tracker has told it of an error" do
            hold.request { hold.reported(false) }

            expect { fail_unreported }.not_to output.to_stderr
          end

          it "says nothing when a raise is the signal, since the request is kept" do
            raising = described_class.new(logger: logger, signal: :raise, warn_untold: true)

            expect { expect { raising.request { raise boom } }.to raise_error(boom) }.not_to output.to_stderr
            expect(logger.ended).to eq [:kept]
          end
        end
      end

      it "counts the requests that were written" do
        allow(logger).to receive(:keep_held).and_return(true, false)
        2.times { hold.request { hold.failed } }

        expect(hold.kept).to eq 1
      end

      it "ends nothing of its own when a later recording took the thread over during its request" do
        later_logger = logger.class.new
        later = described_class.new(logger: later_logger)
        hold.request { later.request { nil } }

        expect(later_logger.ended).to eq [:discarded]
        expect(logger.ended).to eq []
      end

      it "starts afresh on a thread an earlier recording left mid-request" do
        earlier = described_class.new(logger: logger)
        earlier.tree_began(tree)

        hold.request { nil }
        expect(logger.ended).to eq [:discarded]
      end
    end

    RSpec.shared_examples "recording only what failed" do
      around do |example|
        Dir.mktmpdir do |dir|
          @dir = File.realpath(dir)
          example.run
        end
      end

      let(:recording) { File.join(@dir, "recording") }
      let(:signal) { :raise }
      let(:logger) { Native.logger(recording_dir: recording, hold: true) }
      let(:hold) { Hold.new(logger: logger, signal: signal) }

      before do
        Trace.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                    capture: Capture.new(mechanism: mechanism, tier: 4, hold: hold))
      end

      after { finish }

      def finish
        Trace.stop
        logger.finish!
      end

      def load_class(body)
        name = "HoldFixture#{SecureRandom.hex(6)}"
        path = File.join(@dir, "#{name.downcase}.rb")
        File.write(path, "class #{name}\n#{body}\nend\n")
        load path
        Object.const_get(name)
      end

      let(:account) do
        load_class(<<~RUBY)
          def title = nickname.upcase
          def nickname = @nickname
          def greeting = "hello"
          def rescued
            title
          rescue NoMethodError
            greeting
          end
          def halted = throw(:halt)
          def walk(steps) = steps.times { greeting }
          def each_greeting = Enumerator.new { |out| 2.times { out << greeting } }
        RUBY
      end

      def segments
        finish
        Dir.exist?(recording) ? Dir.children(recording).sort : []
      end

      def trees
        finish
        Query.load(recording).trees
      end

      def names(tree) = tree.nodes.map { |node| node.callee.name }

      it "lets a call end as the program wrote it when recording stopped under it" do
        stopper = load_class("  def stop = RuntimeAnalysis::Trace.stop\n  def outer = [stop, :done].last")

        expect(stopper.new.outer).to eq :done
      end

      it "keeps a tree that failed after recording stopped under it" do
        stopper = load_class("  def stop = RuntimeAnalysis::Trace.stop\n  def outer = [stop, nil.upcase].last")

        expect { stopper.new.outer }.to raise_error(NoMethodError)
        expect(Trace.stats).to include(kept: 1)
      end

      it "counts the requests it kept, and the largest it held, in the recorder's stats" do
        expect { account.new.title }.to raise_error(NoMethodError)
        account.new.greeting

        expect(Trace.stats).to include(kept: 1, largest_request: be_positive)
      end

      it "lets another thread's tree end while recording is being started again without a hold" do
        waiter = load_class("  def wait(queue) = queue.pop").new
        queue = Queue.new
        thread = Thread.new { waiter.wait(queue) }
        Thread.pass until thread.status == "sleep"
        builders = Object.new
        builders.define_singleton_method(:to_a) { [queue << :go, thread.join].clear }
        Trace.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                    capture: Capture.new(mechanism: mechanism, builders: builders))

        expect(thread.value).to eq :go
      end

      it "keeps the objects an error unwinds through, the one nearest the raise first, while the request is open" do
        outer = load_class("  def ask(other) = other.title").new
        inner = account.new
        kept = Trace.request("GET /title") do
          begin
            outer.ask(inner)
          rescue NoMethodError
            nil
          end
          hold.alive
        end

        expect(kept).to eq [inner, outer]
      end

      it "writes nothing for a tree that ends well" do
        account.new.greeting

        expect(segments).to be_empty
      end

      it "writes a tree whose root an exception left, with the nil's return and the raise" do
        expect { account.new.title }.to raise_error(NoMethodError)

        tree = trees.first
        expect(segments.length).to eq 1
        expect(names(tree)).to eq %w[title nickname]
        expect(tree.nodes.last.return.klass).to eq "NilClass"
        expect(tree.nodes.first.unwind).to have_attributes(klass: "NoMethodError", missing: "upcase")
      end

      it "writes each failed tree as a segment of its own and none of the healthy ones between" do
        subject = account.new
        subject.greeting
        expect { subject.title }.to raise_error(NoMethodError)
        subject.greeting
        expect { subject.title }.to raise_error(NoMethodError)
        subject.greeting

        expect(trees.map { |tree| names(tree) }).to eq [%w[title nickname], %w[title nickname]]
        expect(segments.length).to eq 2
      end

      it "writes nothing for a tree that rescued its own exception" do
        expect(account.new.rescued).to eq "hello"

        expect(segments).to be_empty
      end

      it "writes nothing for a tree a throw left" do
        catch(:halt) { account.new.halted }

        expect(segments).to be_empty
      end

      it "writes a request once, with its healthy trees beside the one that raised" do
        subject = account.new
        Trace.request("GET /title") do
          subject.greeting
          subject.title
        rescue NoMethodError
          subject.greeting
        end

        expect(segments.length).to eq 1
        expect(trees.map { |tree| names(tree) }).to eq [%w[greeting], %w[title nickname], %w[greeting]]
        expect(trees.map(&:entry_point).uniq).to eq ["GET /title"]
      end

      it "writes the request a kept tree ran inside a spec example, by name, beside the example's" do
        subject = account.new
        Trace.with_entry_point("spec/requests/title_spec.rb:4") do
          Trace.request("GET /title") do
            subject.title
          rescue NoMethodError
            nil
          end
        end

        rows = File.readlines(File.join(recording, segments.first)).map { |line| JSON.parse(line) }
        strings = rows.select { |row| row.first == Recording.opcode(:dict) }.to_h { |_, id, string| [id, string] }
        inner = rows.select { |row| row.first == Recording.opcode(:inner_entry) }
        expect(inner.map { |_, _tree, id| strings.fetch(id) }).to eq ["GET /title"]
        expect(trees.map(&:entry_point)).to eq ["spec/requests/title_spec.rb:4"]
      end

      it "writes nothing for a request whose trees all ended well" do
        Trace.request("GET /greeting") { 2.times { account.new.greeting } }

        expect(segments).to be_empty
      end

      it "keeps a request that raised from code that is not recorded" do
        subject = account.new
        expect { Trace.request { subject.greeting && raise("outside") } }.to raise_error("outside")

        expect(trees.map { |tree| names(tree) }).to eq [%w[greeting]]
      end

      it "keeps a tree that a fiber ran inside the one that failed" do
        subject = account.new
        greetings = subject.each_greeting
        Trace.request do
          greetings.next
          subject.title
        rescue NoMethodError
          nil
        end

        expect(trees.flat_map { |tree| names(tree) }).to include("greeting", "title")
      end

      it "counts what it wrote in the recorder's stats" do
        expect { account.new.title }.to raise_error(NoMethodError)
        account.new.greeting

        expect(Trace.stats).to include(kept: 1)
      end

      it "records a repeated call without going back to Ruby after a request is discarded" do
        subject = account.new
        2.times { subject.walk(3) }
        slow = Native.stats[:slow]
        subject.walk(3)

        expect(Native.stats[:slow] - slow).to eq 1
      end

      context "when a request is larger than the ring" do
        let(:logger) { Native.logger(recording_dir: recording, hold: true, ring: 2048) }

        it "keeps the end of the tree, still named and with every ancestor, and says rows were lost" do
          subject = account.new
          Trace.request("GET /long") do
            subject.walk(200)
            subject.title
          rescue NoMethodError
            nil
          end

          held = File.readlines(File.join(recording, segments.first)).map { |line| JSON.parse(line) }[1]
          cut, failed = trees
          expect(held[1]).to be_positive
          expect(names(failed)).to eq %w[title nickname]
          expect(names(cut).uniq).to eq %w[walk greeting]
          expect(cut.nodes.first.call.inferred).to be true
          expect([cut, failed].map(&:entry_point)).to eq ["GET /long", "GET /long"]
        end

        it "keeps the request a spec example's tree ran, although the rows that named it were lost" do
          subject = account.new
          Trace.with_entry_point("spec/requests/long_spec.rb:4") do
            Trace.request("GET /long") do
              subject.walk(200)
              subject.title
            rescue NoMethodError
              nil
            end
          end

          rows = File.readlines(File.join(recording, segments.first)).map { |line| JSON.parse(line) }
          strings = rows.select { |row| row.first == Recording.opcode(:dict) }.to_h { |_, id, string| [id, string] }
          inner = rows.select { |row| row.first == Recording.opcode(:inner_entry) }
          expect(rows[1][1]).to be_positive
          expect(inner.map { |_, _tree, id| strings.fetch(id) }).to eq ["GET /long", "GET /long"]
          expect(inner.map { |_, tree, _| tree }).to eq(trees.map { |tree| tree.uuid.split("-").last.to_i })
          expect(trees.map(&:entry_point)).to eq ["spec/requests/long_spec.rb:4"] * 2
        end
      end

      context "when the error tracker is the signal" do
        let(:signal) { :tracker }

        it "writes nothing for an exception the tracker was not told of" do
          expect { account.new.title }.to raise_error(NoMethodError)

          expect(segments).to be_empty
        end

        it "writes the request the tracker reported an error in" do
          subject = account.new
          Trace.request do
            subject.title
          rescue NoMethodError
            Trace.reported(false)
          end

          expect(trees.map { |tree| names(tree) }).to eq [%w[title nickname]]
          expect(Trace.stats).to include(reported_outside_request: 0)
        end

        it "counts a report that came with no request open, in the recorder's stats" do
          Trace.reported(false)

          expect(Trace.stats).to include(reported_outside_request: 1)
        end

        it "counts none for a report of an error whose job was kept as it ended" do
          Trace.reported(true)

          expect(Trace.stats).to include(reported_outside_request: 0)
        end

        it "writes the request the tracker was told of after its trees had ended" do
          subject = account.new
          Trace.request do
            subject.title
          rescue NoMethodError
            Trace.keep_request
          end

          expect(trees.map { |tree| names(tree) }).to eq [%w[title nickname]]
        end
      end

      it "writes every failed request and no healthy one, from many threads at once", :stress do
        subject = account.new
        threads = Array.new(8) do |thread|
          Thread.new do
            150.times do |index|
              Trace.request("GET /#{thread}/#{index}") do
                subject.walk(index % 9)
                subject.title if (index % 7).zero?
              rescue NoMethodError
                nil
              end
            end
          end
        end
        threads.each(&:join)

        failed = (0...8).flat_map { |thread| (0...150).step(7).map { |index| "GET /#{thread}/#{index}" } }
        expect(segments.length).to eq failed.length
        expect(trees.map(&:entry_point).uniq).to match_array failed
      end

      it "keeps threads apart: one fails while another is mid-request" do
        subject = account.new
        entered = Queue.new
        release = Queue.new
        healthy = Thread.new do
          Trace.request("GET /healthy") do
            subject.greeting
            entered << true
            release.pop
            subject.greeting
          end
        end
        entered.pop
        expect { Trace.request("GET /failing") { subject.title } }.to raise_error(StandardError)
        release << true
        healthy.join

        expect(trees.map(&:entry_point)).to eq ["GET /failing"]
      end
    end

    RSpec.describe Hold, "through a recording",
                   mutant_expression: %w[RuntimeAnalysis::Trace::Hold* RuntimeAnalysis::Trace::Mechanism::NativeAsks*
                                         RuntimeAnalysis::Trace::Mechanism::NativeSync*
                                         RuntimeAnalysis::Trace::Recorder*] do
      context "with the C wrapper", :extension do
        let(:mechanism) { :native }

        include_examples "recording only what failed"
      end

      context "with a wrapper written in Ruby", :extension do
        let(:mechanism) { :ruby }

        include_examples "recording only what failed"
      end
    end
  end
end
