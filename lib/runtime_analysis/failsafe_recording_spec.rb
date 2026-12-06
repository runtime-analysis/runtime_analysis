# frozen_string_literal: true

require "runtime_analysis"
require "runtime_analysis/recording/ruby_sink"
require "tmpdir"
require "securerandom"
require "stringio"
require "timeout"

module RuntimeAnalysis
  module Trace
    RSpec.shared_examples "a recorder that cannot hurt the program it records" do
      around do |example|
        Dir.mktmpdir do |dir|
          @dir = File.realpath(dir)
          Failsafe.reset
          Failsafe.strict = false
          Timeout.timeout(20) { example.run }
        ensure
          Failsafe.strict = true
          Failsafe.reset
        end
      end

      let(:recording) { File.join(@dir, "recording") }
      let(:fault) { NoMethodError.new("undefined method 'ownr' for nil") }
      let(:host) { host_class.new }
      let(:host_class) do
        name = "FailsafeHost#{SecureRandom.hex(6)}"
        path = File.join(@dir, "#{name.downcase}.rb")
        File.write(path, <<~RUBY)
          class #{name}
            def value(number) = double(number) + 1
            def double(number) = number * 2
            def labelled(name:) = name.to_s
            def tagged(**tags) = tags.size
            def tagging(**tags) = tagged(**tags)
            def explode(error) = raise(error)
            def title = nickname.upcase
            def nickname = nil
            def serve = RuntimeAnalysis::Trace.request("GET /a") { :served }
          end
        RUBY
        load path
        Object.const_get(name)
      end

      before do
        Trace.start(logger: logger, inclusion: Inclusion.new(included: [@dir]),
                    capture: Capture.new(mechanism: mechanism, tier: 4, hold: hold))
      end

      after do
        Trace.stop
        logger.finish!
      end

      def fault_at(target, *points)
        points.each { |point| allow(target).to receive(point).and_raise(fault) }
      end

      def reported
        original = $stderr
        $stderr = StringIO.new
        yield
        $stderr.string
      ensure
        $stderr = original
      end

      def explode_with(error)
        yield if block_given?
        host.explode(error)
      rescue StandardError => e
        e
      end

      def own_frames(error)
        error.backtrace.grep_v(%r{\(runtime_analysis wrapper\)|lib/runtime_analysis/(?!.*_spec\.rb)})
      end

      def expect_an_untouched_program(&inject)
        errors = [RuntimeError.new("before the fault"), RuntimeError.new("the program's own")]
        before, after = errors.each_with_index.map { |error, index| explode_with(error, &(inject if index == 1)) }

        expect(after).to equal errors.last
        expect(own_frames(after)).to eq own_frames(before)
        expect(Array.new(3) { host.value(2) }).to eq [5, 5, 5]
        expect(host.labelled(name: :x)).to eq "x"
      end

      shared_examples "a fault that is caught" do |target, *points|
        it "returns the program's values and raises its exceptions unchanged, and says so once" do
          report = reported { expect_an_untouched_program { fault_at(send(target), *points) } }

          expect(Failsafe.errors).to be_positive
          expect(report.scan("runtime_analysis: an error inside the recorder").length).to eq 1
          expect(RuntimeAnalysis.stats).to include(errors: Failsafe.errors, last_error: /\ANoMethodError at /)
        end
      end

      let(:registry) { Trace.registry }

      context("when a call cannot be written") { include_examples "a fault that is caught", :logger, :log_call }
      context("when a return cannot be written") do
        include_examples "a fault that is caught", :logger, :log_return, :name_id
      end
      context("when a raise cannot be written") { include_examples "a fault that is caught", :logger, :log_unwind }
      context("when keywords cannot be written") { include_examples "a fault that is caught", :logger, :log_kwargs }
      context("when the method is not in the registry") { include_examples "a fault that is caught", :registry, :fetch }

      it "defines a method from a method object when the wrapper it may be cannot be looked for" do
        double = host.method(:double)
        fault_at(Trace.instance_variable_get(:@installer), :wraps?)

        reported { expect(host_class.send(:define_method, :twice, double)).to eq :twice }
        expect(Failsafe.errors).to be_positive
      end

      it "makes the call as the program wrote it when a keyword new to the wrapper cannot be named" do
        sizes = []
        reported do
          %i[first second].each do |tag|
            fault_at(logger, :name_id) if tag == :second
            sizes << host.tagging(tag => 1)
          end
        end

        expect(sizes).to eq [1, 1]
      end

      it "runs the program when the fiber's state cannot be had at any step" do
        allow(State).to receive(:current).and_raise(fault)

        reported { expect([host.value(2), host.labelled(name: :x)]).to eq [5, "x"] }
        expect { reported { host.explode(RuntimeError.new("the program's own")) } }.to raise_error("the program's own")
      end

      it "lets a nil error through as the program raised it" do
        fault_at(logger, :log_unwind, :log_return)

        reported { expect { host.title }.to raise_error(NoMethodError, /upcase/) }
      end

      it "switches itself off after #{Failsafe.limit} faults, and the program goes on" do
        fault_at(logger, :log_call)

        report = reported { expect(Array.new(Failsafe.limit) { host.value(2) }).to all(eq 5) }

        expect(report).to match(/Recording is off for process #{Process.pid}/)
        expect(Trace).not_to be_enabled
        expect(RuntimeAnalysis.stats).to include(switched_off: true, running: false)
        expect(host.value(3)).to eq 7
      end

      it "does not leave a thread waiting on one a fault would have killed" do
        fault_at(logger, :log_call)
        entered = Queue.new
        release = Queue.new

        reported do
          worker = Thread.new do
            Trace.request("GET /a") do
              host.value(2)
              entered << true
              release.pop
              host.value(3)
            end
          end
          entered.pop
          release << true
          expect(worker.value).to eq 7
        end
      end

      context "with a request made under a spec example's entry point" do
        around { |example| Trace.with_entry_point("spec/requests/a_spec.rb:3") { example.run } }

        before { allow(logger).to receive(:log_inner_entry).and_call_original }

        def stamped = have_received(:log_inner_entry).with(stack_uuid: Integer, identity: "GET /a")

        it "stamps the request on a tree that opens inside it and on none after it" do
          Trace.request("GET /a") { host.value(1) }
          host.value(2)

          expect(logger).to stamped.once
        end

        it "stamps the request on the tree it began inside" do
          expect(host.serve).to eq :served
          expect(logger).to stamped.once
        end

        it "runs the request when the fiber's state cannot be had to name it" do
          allow(State).to receive(:current).and_raise(fault)

          reported { expect(Trace.request("GET /a") { :served }).to eq :served }
          expect(Failsafe.errors).to be_positive
        end

        it "runs what the controller's hook wraps when the fiber's state cannot be had to name it" do
          allow(State).to receive(:current).and_raise(fault)

          reported { expect(Trace.with_inner_entry("GET /a") { :served }).to eq :served }
          expect(Failsafe.errors).to eq 2
        end

        it "leaves the name of the request it is inside to a request that has no name of its own" do
          seen = Trace.request("GET /a") { Trace.request { Trace.inner_entry } }

          expect(seen).to eq "GET /a"
        end

        it "runs the request, named, when the tree in flight cannot be stamped" do
          fault_at(Trace.instance_variable_get(:@recorder), :stamp_inner_entry)

          reported { expect(Trace.request("GET /a") { Trace.inner_entry }).to eq "GET /a" }
          expect([Failsafe.errors, Trace.inner_entry]).to eq [1, nil]
        end

        it "runs the request when its name cannot be taken off the fiber as it ends" do
          state = State.current
          served = nil
          reported do
            served = Trace.request("GET /a") do
              allow(state).to receive(:inner_entry=).and_raise(fault)
              :served
            end
          end
          allow(state).to receive(:inner_entry=).and_call_original
          state.inner_entry = nil

          expect([served, Failsafe.errors]).to eq [:served, 1]
        end

        it "stamps nothing once recording has stopped" do
          Trace.stop
          fault_at(Trace.instance_variable_get(:@recorder), :stamp_inner_entry)

          expect(Trace.request("GET /a") { :served }).to eq :served
          expect(Failsafe.errors).to eq 0
        end
      end

      it "raises the fault in the gem's own specs, where it is a bug to be seen" do
        Failsafe.strict = true
        fault_at(logger, :log_call)

        expect { host.value(2) }.to raise_error(fault)
      end
    end

    RSpec.shared_examples "a hold that cannot hurt the program it records" do
      let(:hold) { Hold.new(logger: logger, signal: :raise) }
      let(:logger) { Native.logger(recording_dir: recording, hold: true) }

      context("when a name cannot be had") { include_examples "a fault that is caught", :logger, :name_id }
      context("when a tree's start cannot be noted") { include_examples "a fault that is caught", :hold, :tree_began }
      context("when a tree's end cannot be noted") { include_examples "a fault that is caught", :hold, :tree_ended }
      context("when an object an error unwound through cannot be kept") do
        include_examples "a fault that is caught", :hold, :keep_alive
      end
      context("when a request cannot be discarded") do
        include_examples "a fault that is caught", :logger, :discard_held
      end
      context("when a request cannot be kept") { include_examples "a fault that is caught", :logger, :keep_held }

      %i[enter_scope leave_scope raised].each do |point|
        it "runs a request whose hold fails at #{point}" do
          fault_at(hold, point)
          mine = RuntimeError.new("the program's own")

          reported do
            expect(Trace.request("GET /a") { host.value(2) }).to eq 5
            expect { Trace.request("GET /b") { host.explode(mine) } }.to raise_error(mine)
          end
          expect(Failsafe.errors).to be_positive
        end
      end

      it "runs a request when the fiber's state cannot be had to name it" do
        allow(State).to receive(:current).and_raise(fault)

        reported { expect(Trace.request("GET /a") { :served }).to eq :served }
        expect(Failsafe.errors).to be_positive
      end

      it "runs a request when the recorder cannot be asked for its hold" do
        fault_at(Trace.instance_variable_get(:@recorder), :hold)

        reported { expect(Trace.request("GET /a") { :served }).to eq :served }
        expect(Failsafe.errors).to be_positive
      end

      it "runs a request whose name cannot be taken off the fiber when it ends" do
        served = nil
        reported do
          served = Trace.request("GET /a") do
            allow(State).to receive(:current).and_raise(fault)
            :served
          end
        end
        allow(State).to receive(:current).and_call_original
        Trace.entry_point = nil

        expect([served, Failsafe.errors]).to eq [:served, 1]
      end

      it "leaves the hold alone once recording has stopped" do
        Trace.stop
        fault_at(hold, :request, :failed, :open?)

        expect(Trace.request("GET /a") { [Trace.keep_request, Trace.nil_origin(fault)] }).to eq [nil, nil]
        expect(Failsafe.errors).to eq 0
      end

      it "tells a tracker nothing of a nil when the hold fails" do
        fault_at(hold, :open?)

        reported { expect(Trace.request("GET /a") { Trace.nil_origin(fault) || :served }).to eq :served }
        expect(Failsafe.errors).to be_positive
      end

      it "keeps no request for a tracker when the hold fails" do
        fault_at(hold, :failed)

        reported { expect(Trace.request("GET /a") { Trace.keep_request || :served }).to eq :served }
      end

      it "keeps no request for a tracker's report when the hold fails, and lets the tracker's callback go on" do
        fault_at(hold, :reported)

        reported { expect(Trace.request("GET /a") { Trace.reported(false) || :served }).to eq :served }
      end

      it "records in a forked child whose streams cannot be opened", :fork do
        reader, writer = IO.pipe
        pid = fork do
          reader.close
          allow(Native).to receive(:reset_after_fork).and_raise(fault)
          value = nil
          reported { value = host.value(2) }
          writer.write(JSON.generate([value, Failsafe.errors]))
          writer.close
          exit!(0)
        end
        writer.close
        value, errors = JSON.parse(reader.read)
        Process.wait(pid)

        expect(value).to eq 5
        expect(errors).to be_positive
      end
    end

    RSpec.describe Failsafe, "around a recording",
                   mutant_expression: %w[RuntimeAnalysis::Failsafe RuntimeAnalysis::Trace::Mechanism::NativeAsks*
                                         RuntimeAnalysis::Trace::Hold* RuntimeAnalysis::Trace::Hold::Requests*
                                         RuntimeAnalysis::Trace::Entries*
                                         RuntimeAnalysis::Trace::Recorder::TreeSteps*
                                         RuntimeAnalysis::Trace::Recorder::SafeSteps*
                                         RuntimeAnalysis::Trace.unwrapped] do
      context "with the C wrapper", :extension do
        let(:mechanism) { :native }

        include_examples "a recorder that cannot hurt the program it records"
        include_examples "a hold that cannot hurt the program it records"
      end

      context "with a wrapper written in Ruby", :extension do
        let(:mechanism) { :ruby }

        include_examples "a recorder that cannot hurt the program it records"
        include_examples "a hold that cannot hurt the program it records"
      end

      context "with the wrapper that needs no extension" do
        let(:mechanism) { :pure }
        let(:hold) { nil }
        let(:configuration) { Configuration.new.tap { |config| config.recording_dir = recording } }
        let(:logger) { Recording.open(configuration.tap { |config| config.mechanism = mechanism }) }

        include_examples "a recorder that cannot hurt the program it records"
      end
    end
  end
end
