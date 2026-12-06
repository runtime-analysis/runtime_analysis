# frozen_string_literal: true

require "json"
require "tmpdir"

module RuntimeAnalysis
  RSpec.describe RuntimeAnalysis,
                 mutant_expression: RuntimeAnalysis.singleton_methods(false).map { |name| "RuntimeAnalysis.#{name}" } +
                                    ["RuntimeAnalysis::Trace::Entries*"] do
    before do
      RuntimeAnalysis.instance_variable_set(:@configuration, nil)
      RuntimeAnalysis.instance_variable_set(:@running, nil)
      RuntimeAnalysis.instance_variable_set(:@logger, nil)
    end

    def tolerating_faults
      Failsafe.reset
      Failsafe.strict = false
      yield
    ensure
      Failsafe.strict = true
      Failsafe.reset
    end

    it "is not running until it is started" do
      expect(RuntimeAnalysis.running?).to be false
    end

    it "has a version number" do
      expect(VERSION).not_to be nil
    end

    describe "entry-point identity" do
      after { RuntimeAnalysis.entry_point = nil }

      it "delegates the current entry point to the tracer" do
        RuntimeAnalysis.entry_point = "spec/foo_spec.rb:7"
        expect(RuntimeAnalysis.entry_point).to eq "spec/foo_spec.rb:7"
      end

      it "keeps an entry point that is already set when framework glue offers another" do
        inner = RuntimeAnalysis.with_entry_point_unless_set("GET /x") { RuntimeAnalysis.entry_point }
        expect(inner).to eq "GET /x"

        RuntimeAnalysis.entry_point = "spec/requests/x_spec.rb:4"
        kept = RuntimeAnalysis.with_entry_point_unless_set("GET /x") { RuntimeAnalysis.entry_point }
        expect(kept).to eq "spec/requests/x_spec.rb:4"
      end

      it "names what framework glue offers as the inner entry while another entry point is set" do
        seen = RuntimeAnalysis.with_entry_point("spec/requests/x_spec.rb:4") do
          RuntimeAnalysis.with_entry_point_unless_set("GET /x") { RuntimeAnalysis.inner_entry }
        end

        expect([seen, RuntimeAnalysis.inner_entry]).to eq ["GET /x", nil]
      end

      it "puts back the inner entry it replaced, and when the block raises" do
        seen = RuntimeAnalysis.with_inner_entry("GET /outer") do
          begin
            RuntimeAnalysis.with_inner_entry("GET /inner") { raise "boom" }
          rescue RuntimeError
            nil
          end
          RuntimeAnalysis.inner_entry
        end

        expect([seen, RuntimeAnalysis.inner_entry]).to eq ["GET /outer", nil]
      end

      it "names a request made under an entry point as its inner entry, and holds it as any request" do
        seen = RuntimeAnalysis.with_entry_point("spec/x_spec.rb:3") do
          RuntimeAnalysis.request("GET /x") { [RuntimeAnalysis.entry_point, RuntimeAnalysis.inner_entry] }
        end

        expect([seen, RuntimeAnalysis.inner_entry]).to eq [["spec/x_spec.rb:3", "GET /x"], nil]
      end

      it "scopes an entry point to a block and restores the previous value" do
        RuntimeAnalysis.entry_point = "outer"
        inside = RuntimeAnalysis.with_entry_point("inner") { RuntimeAnalysis.entry_point }

        expect(inside).to eq "inner"
        expect(RuntimeAnalysis.entry_point).to eq "outer"
      end
    end

    describe ".request and .keep_request" do
      it "runs the block and returns its value when nothing is recording" do
        expect(RuntimeAnalysis.request("GET /x") { :served }).to eq :served
        expect(RuntimeAnalysis.request { :unnamed }).to eq :unnamed
        expect(RuntimeAnalysis.keep_request).to be_nil
      end

      it "names the request as the entry point of its call trees, unless one is set already" do
        inside = RuntimeAnalysis.request("GET /x") { RuntimeAnalysis.entry_point }
        kept = RuntimeAnalysis.with_entry_point("spec/x_spec.rb:3") do
          RuntimeAnalysis.request("GET /x") { RuntimeAnalysis.entry_point }
        end

        expect([inside, kept, RuntimeAnalysis.entry_point]).to eq ["GET /x", "spec/x_spec.rb:3", nil]
      end
    end

    describe ".stats" do
      it "reports sink and novelty counters without raising, whether or not tracing is running" do
        RuntimeAnalysis.finish! if RuntimeAnalysis.running?

        stats = RuntimeAnalysis.stats
        expect([true, false]).to include(stats[:running])
        expect(stats).to include(:dropped, :streams, :disabled)
        expect(stats[:dropped]).to be >= 0
      end
    end

    describe ".configure" do
      it "hands back the configuration to a caller that only reads it" do
        expect(RuntimeAnalysis.configure).to be(RuntimeAnalysis.configuration)
      end

      it "yields the configuration and returns it" do
        returned = RuntimeAnalysis.configure { |c| c.recording_dir = "/tmp/ra-test" }

        expect(returned).to be(RuntimeAnalysis.configuration)
        expect(RuntimeAnalysis.configuration.recording_dir).to eq "/tmp/ra-test"
      end

      it "memoizes a single configuration" do
        expect(RuntimeAnalysis.configuration).to be(RuntimeAnalysis.configuration)
      end
    end

    describe ".start! / .finish!" do
      let(:logger) { Object.new }
      let(:registry) { Struct.new(:files).new(["app/lesson.rb"]) }
      let(:seen) { Recording.unreported }

      before do
        allow(Recording).to receive(:open).and_return(logger)
        allow(Recording).to receive(:close)
        allow(Trace).to receive_messages(start_configured: nil, stop: nil, registry: registry, seen: seen)
        allow(Host).to receive(:install_job_runners)
        allow(Recording).to receive(:never_wrapped)
        allow(Trace).to receive(:never_wrapped).and_return([:missed])
      end

      after { RuntimeAnalysis.finish! }

      it "opens a recording and starts the tracer, writing to it, as the configuration says" do
        RuntimeAnalysis.start!

        expect(Recording).to have_received(:open).with(RuntimeAnalysis.configuration)
        expect(Trace).to have_received(:start_configured).with(RuntimeAnalysis.configuration, logger)
        expect(RuntimeAnalysis).to be_running
      end

      it "leaves the job runners alone when every call is recorded" do
        RuntimeAnalysis.start!

        expect(Host).not_to have_received(:install_job_runners)
      end

      context "with errors-only recording asked for" do
        before { RuntimeAnalysis.configuration.errors_only = true }

        it "makes each job a request before the tracer starts" do
          RuntimeAnalysis.start!

          expect(Host).to have_received(:install_job_runners).ordered
          expect(Trace).to have_received(:start_configured).ordered
        end

        it "refuses to start as it cannot record, and opens no recording" do
          RuntimeAnalysis.configuration.adaptive = true

          expect { RuntimeAnalysis.start! }.to raise_error(ArgumentError, /adaptive/)
          expect(Recording).not_to have_received(:open)
          expect(RuntimeAnalysis).not_to be_running
        end
      end

      it "does not start a second time while already running" do
        RuntimeAnalysis.start!
        RuntimeAnalysis.start!

        expect(Trace).to have_received(:start_configured).once
      end

      it "stops the tracer, then closes the recording with the files and the trees it recorded, on finish!" do
        RuntimeAnalysis.start!
        RuntimeAnalysis.finish!

        expect(Trace).to have_received(:stop).ordered
        expect(Recording).to have_received(:close)
          .with(RuntimeAnalysis.configuration, logger, ["app/lesson.rb"], seen).ordered
        expect(RuntimeAnalysis).not_to be_running
      end

      it "tells the recording, once closed, which methods were never wrapped" do
        RuntimeAnalysis.start!
        RuntimeAnalysis.finish!

        expect(Recording).to have_received(:close).ordered
        expect(Recording).to have_received(:never_wrapped).with(RuntimeAnalysis.configuration, [:missed]).ordered
      end

      context "when the recorder fails" do
        around { |example| tolerating_faults { example.run } }

        it "finishes at exit without raising when the recording cannot be closed" do
          allow(Recording).to receive(:close).and_raise(Errors.disk_full)
          RuntimeAnalysis.start!

          expect { RuntimeAnalysis.finish! }.to output(/inside the recorder.*Errno::ENOSPC/).to_stderr
          expect(RuntimeAnalysis).not_to be_running
          expect(RuntimeAnalysis.stats).to include(errors: 1)
        end

        it "does not start again in a process where it switched itself off" do
          expect { Failsafe.limit.times { Failsafe.guard { raise "broken" } } }.to output.to_stderr
          RuntimeAnalysis.start!

          expect(Trace).not_to have_received(:start_configured)
          expect(RuntimeAnalysis).not_to be_running
        end
      end

      it "finish! is a no-op when not running" do
        RuntimeAnalysis.finish!

        expect(Trace).not_to have_received(:stop)
      end
    end

    describe "end to end" do
      around { |example| Dir.mktmpdir { |dir| example.run(@dir = dir) } }

      def start_recording
        RuntimeAnalysis.configure do |c|
          c.included = [@dir]
          c.recording_dir = File.join(@dir, "rec")
          yield c if block_given?
        end
        RuntimeAnalysis.start!
      end

      def define(source)
        File.write(File.join(@dir, "fixture.rb"), source)
        load File.join(@dir, "fixture.rb")
      end

      def written
        Dir[File.join(@dir, "rec", "*")].flat_map { |f| File.readlines(f) }.join
      end

      it "records a traced call through the real sink and tracer" do
        start_recording
        define("class RaWidget\n  def spin = :ok\nend\n")
        RaWidget.new.spin
        RuntimeAnalysis.finish!

        expect(written).to include("spin")
      end

      it "leaves what a reload defines alone until the reload is over, then records it" do
        start_recording
        RuntimeAnalysis.pause_discovery
        define("class RaReloaded\n  def early = :ok\n  def late = :ok\nend\n")
        RaReloaded.new.early
        RuntimeAnalysis.resume_discovery
        RaReloaded.new.late
        RuntimeAnalysis.finish!

        expect(written).to include("late")
        expect(written).not_to include("early")
      end

      it "closes the recording as the program exits, once asked to, for one that never calls finish!" do
        Process.wait(fork do
          start_recording
          RuntimeAnalysis.finish_at_exit
          define("class RaExiting\n  def spin = :ok\nend\n")
          RaExiting.new.spin
        end)

        expect(written).to include("spin", '"sources"')
      end

      it "gives a forked worker a manifest of its own, with the parent's settings and only the trees it started" do
        start_recording { |c| c.label = "cluster" }
        define("class RaForked\n  def spin = :ok\nend\n")
        RuntimeAnalysis.with_entry_point("GET /parent") { RaForked.new.spin }
        worker = fork do
          2.times { RuntimeAnalysis.with_entry_point("GET /worker") { RaForked.new.spin } }
          RuntimeAnalysis.finish!
          exit!(0)
        end
        Process.wait(worker)
        RuntimeAnalysis.finish!

        runs = Recording.runs(File.join(@dir, "rec"))
        expect(runs.transform_values(&:run_entry_points))
          .to eq(Process.pid => { "GET /parent": 1 }, worker => { "GET /worker": 2 })
        expect(runs.fetch(worker).to_h).to include(pid: worker, label: "cluster", tier: runs.fetch(Process.pid).tier,
                                                   sources: runs.fetch(Process.pid).sources)
      end

      it "keeps the request a tracker was told of and no other, and says where its nil came from" do
        start_recording do |c|
          c.errors_only = true
          c.error_signal = :tracker
        end
        define("class RaAccount\n  def title = nickname.upcase\n  def nickname = @nickname\nend\n")
        origin = RuntimeAnalysis.request("GET /title") do
          RaAccount.new.title
        rescue NoMethodError => e
          RuntimeAnalysis.keep_request
          RuntimeAnalysis.nil_origin(e)
        end
        RuntimeAnalysis.request("GET /fine") { RaAccount.new.nickname }
        RuntimeAnalysis.finish!

        expect(origin[:sentence]).to include("nil returned by RaAccount#nickname")
        expect(written).to include("GET /title")
        expect(written).not_to include("GET /fine")
      end
    end
  end
end
