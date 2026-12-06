# frozen_string_literal: true

require "runtime_analysis"
require "timeout"

module RuntimeAnalysis
  RSpec.describe Failsafe do
    around do |example|
      described_class.reset
      described_class.strict = false
      example.run
    ensure
      described_class.strict = true
      described_class.reset
    end

    let(:fault) { NoMethodError.new("undefined method 'ownr' for nil") }

    def fail_once
      described_class.guard { raise fault }
    end

    it "gives the block's value when nothing is raised" do
      expect(described_class.guard { :done }).to eq :done
      expect(described_class.errors).to eq 0
    end

    it "catches what the block raises, counts it and answers FAILED" do
      result = nil
      expect { result = fail_once }.to output.to_stderr

      expect(result).to equal Failsafe.failed
      expect(described_class.stats).to include(errors: 1, switched_off: false)
    end

    it "hands out the one object it answers with when it has caught something" do
      result = nil
      expect { result = fail_once }.to output.to_stderr

      expect(result).to equal described_class.failed
      expect(described_class.failed).to be_frozen
    end

    it "says how many frames a mask puts between its block and its caller" do
      outside = caller_locations(0).size
      inside = described_class.masked { caller_locations(0).size }

      expect(described_class.frames).to eq inside - outside
    end

    it "says how many errors it takes before the recorder is switched off" do
      allow(Trace).to receive(:stop)
      expect { (described_class.limit - 1).times { fail_once } }.to output.to_stderr
      short_of_it = described_class.off?
      expect { fail_once }.to output.to_stderr

      expect([described_class.limit, short_of_it, described_class.off?]).to eq [10, false, true]
    end

    it "answers the fallback from attempt" do
      expect { expect(described_class.attempt(:instead) { raise fault }).to eq :instead }.to output.to_stderr
      expect(described_class.attempt(:instead) { :done }).to eq :done
    end

    it "reports the first error on stderr with its class and place, and not its message" do
      expect { fail_once }
        .to output(/\Aruntime_analysis: an error inside the recorder was caught.*NoMethodError at .*_spec\.rb:\d+/)
        .to_stderr
      expect { fail_once }.not_to output(/ownr/).to_stderr
    end

    it "names an error that carries no backtrace by its class alone" do
      stub_const("Placeless", Class.new(StandardError) { def backtrace = nil })

      expect { described_class.guard { raise Placeless, "ownr" } }.to output(/carries on: Placeless\. /).to_stderr
      expect(described_class.stats[:last_error]).to eq "Placeless"
    end

    it "reports to a stderr the program replaced with something that only takes write" do
      stderr = $stderr
      lines = []
      $stderr = Object.new.tap { |io| io.define_singleton_method(:write) { |line| lines << line } }
      fail_once

      expect(lines).to match [/carries on: NoMethodError at/]
    ensure
      $stderr = stderr
    end

    it "reports once, however many follow" do
      expect { fail_once }.to output.to_stderr
      expect { 3.times { fail_once } }.not_to output.to_stderr
      expect(described_class.errors).to eq 4
    end

    it "says in stats what the last error was" do
      expect { fail_once }.to output.to_stderr

      expect(described_class.stats[:last_error]).to match(%r{\ANoMethodError at /[^"]*failsafe_spec\.rb:\d+:in [^"]*\z})
    end

    it "has no last error in stats until something goes wrong, nor after a reset" do
      fresh = described_class.stats
      expect { fail_once }.to output.to_stderr
      described_class.reset

      expect([fresh, described_class.stats]).to all eq(errors: 0, switched_off: false, last_error: nil, hook_errors: 0)
    end

    it "does not wait for a stderr that cannot take the line now" do
      original = $stderr
      reader, writer = IO.pipe
      nil until writer.write_nonblock("x" * 65_536, exception: false) == :wait_writable
      $stderr = writer

      expect(Thread.new { fail_once }.join(2)&.value).to equal Failsafe.failed
    ensure
      $stderr = original
      [reader, writer].each(&:close)
    end

    it "catches a script error and a stack that ran out" do
      expect do
        described_class.guard { raise NotImplementedError }
        described_class.guard { raise SystemStackError }
      end.to output.to_stderr

      expect(described_class.errors).to eq 2
    end

    it "lets a signal and an exit through" do
      expect { described_class.guard { raise Interrupt } }.to raise_error(Interrupt)
      expect { described_class.guard { exit 3 } }.to raise_error(SystemExit)
      expect(described_class.errors).to eq 0
    end

    it "holds back an exception another thread raises, and lets it through when the guard is left" do
      inside = Queue.new
      raised = Queue.new
      thread = Thread.new do
        Thread.current.report_on_exception = false
        Thread.current.abort_on_exception = false
        described_class.guard do
          inside << true
          raised.pop
          :finished
        end
      end
      inside.pop
      thread.raise(Errors.timed_out, "from outside")
      raised << true

      expect { thread.value }.to raise_error(Errors.timed_out, "from outside")
      expect(described_class.errors).to eq 0
    end

    describe ".masked and .rescued, for several steps under one mask" do
      it "catches and counts what a step raises, and goes on to the next" do
        steps = nil
        expect do
          steps = described_class.masked do
            [described_class.rescued { raise fault }, described_class.rescued { :next }]
          end
        end.to output.to_stderr

        expect(steps).to eq [Failsafe.failed, :next]
        expect(described_class.errors).to eq 1
      end

      it "holds back an exception another thread raises until the mask is left" do
        inside = Queue.new
        raised = Queue.new
        reached = []
        thread = Thread.new do
          Thread.current.report_on_exception = false
          Thread.current.abort_on_exception = false
          described_class.masked do
            inside << true
            raised.pop
            reached << described_class.rescued { :finished }
          end
        end
        inside.pop
        thread.raise(Errors.timed_out, "from outside")
        raised << true

        expect { thread.value }.to raise_error(Errors.timed_out, "from outside")
        expect(reached).to eq [:finished]
        expect(described_class.errors).to eq 0
      end

      it "knows how many frames a mask puts between its block and its caller" do
        outside = caller_locations(0).size
        inside = described_class.masked { caller_locations(0).size }

        expect(inside - outside).to eq Failsafe.frames
        expect(Failsafe.frames).to be_positive
      end
    end

    it "is still standing when stderr is closed" do
      original = $stderr
      $stderr = IO.pipe.last.tap(&:close)

      expect(fail_once).to equal Failsafe.failed
    ensure
      $stderr = original
    end

    context "after LIMIT errors" do
      before { allow(Trace).to receive(:stop) }

      def fail_to_the_limit
        Failsafe.limit.times { fail_once }
      end

      it "switches the recorder off and says so once" do
        expect { fail_to_the_limit }
          .to output(/10 errors inside the recorder, the last NoMethodError at .*off for process #{Process.pid}\.\n\z/)
          .to_stderr

        expect(Trace).to have_received(:stop).once
        expect(described_class.stats).to include(errors: 10, switched_off: true)
      end

      it "stays quiet and stays off for the errors after" do
        expect { fail_to_the_limit }.to output.to_stderr
        expect { fail_once }.not_to output.to_stderr

        expect(Trace).to have_received(:stop).once
      end

      it "is switched off even when stopping raises" do
        allow(Trace).to receive(:stop).and_raise(RuntimeError)

        expect { fail_to_the_limit }.to output.to_stderr
        expect(described_class.off?).to be true
      end
    end

    describe "around a block of the app's that the recorder was asked to run" do
      def fail_in_host(error = fault)
        described_class.host { raise error }
      end

      it "gives the block's value when nothing is raised" do
        expect(described_class.host { :done }).to eq :done
        expect(described_class.stats).to include(hook_errors: 0)
      end

      it "catches what the block raises, answers FAILED and counts it apart from the recorder's own" do
        result = nil
        expect { result = fail_in_host }.to output.to_stderr

        expect(result).to equal Failsafe.failed
        expect(described_class.stats).to eq(errors: 0, switched_off: false, last_error: nil, hook_errors: 1)
      end

      it "reports the first on stderr as the app's block, with its class and place and not its message" do
        before = Regexp.escape("runtime_analysis: the block given to RuntimeAnalysis.reported raised and its " \
                               "error was caught: KeyError at ")
        after = Regexp.escape(". Later ones are counted in RuntimeAnalysis.stats[:hook_errors] and not reported.\n")

        expect { fail_in_host(KeyError.new("secret-token")) }
          .to output(/\A#{before}[^\n]*failsafe_spec\.rb:\d+:in [^\n]*#{after}\z/).to_stderr
      end

      it "reports once, however many follow" do
        expect { fail_in_host }.to output.to_stderr
        expect { 2.times { fail_in_host } }.not_to output.to_stderr
        expect(described_class.stats).to include(hook_errors: 3)
      end

      it "catches a script error and a stack that ran out" do
        expect do
          fail_in_host(NotImplementedError.new)
          fail_in_host(SystemStackError.new)
        end.to output.to_stderr

        expect(described_class.stats).to include(hook_errors: 2)
      end

      it "lets a signal and an exit through" do
        expect { described_class.host { raise Interrupt } }.to raise_error(Interrupt)
        expect { described_class.host { exit 3 } }.to raise_error(SystemExit)
        expect(described_class.stats).to include(hook_errors: 0)
      end

      it "never switches the recorder off" do
        expect { (Failsafe.limit + 1).times { fail_in_host } }.to output.to_stderr

        expect(described_class.stats).to include(hook_errors: Failsafe.limit + 1, switched_off: false)
        expect(described_class.off?).to be false
      end

      it "catches it when strict too, since the fault is not the recorder's" do
        described_class.strict = true

        expect { expect(fail_in_host).to equal Failsafe.failed }.to output.to_stderr
      end

      it "counts from nothing again after a reset, and reports the next" do
        expect { fail_in_host }.to output.to_stderr
        described_class.reset

        expect(described_class.stats).to include(hook_errors: 0)
        expect { fail_in_host }.to output(/block given to RuntimeAnalysis.reported/).to_stderr
      end

      it "holds back an exception another thread raises, and lets it through when the block is left" do
        inside = Queue.new
        raised = Queue.new
        thread = Thread.new do
          Thread.current.report_on_exception = false
          Thread.current.abort_on_exception = false
          described_class.host do
            inside << true
            raised.pop
            :finished
          end
        end
        inside.pop
        thread.raise(Errors.timed_out, "from outside")
        raised << true

        expect { thread.value }.to raise_error(Errors.timed_out, "from outside")
        expect(described_class.stats).to include(hook_errors: 0)
      end
    end

    context "when strict, as the gem's own specs are" do
      before { described_class.strict = true }

      it "raises the fault as it is" do
        expect { fail_once }.to raise_error(fault)
        expect(described_class.errors).to eq 0
      end
    end
  end
end
