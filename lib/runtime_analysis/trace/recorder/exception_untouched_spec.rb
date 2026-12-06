# frozen_string_literal: true

require "runtime_analysis/trace"
require "tmpdir"
require "securerandom"

module RuntimeAnalysis
  module Trace
    class Recorder
      class UnwindLogger
        attr_reader :calls, :unwinds

        def initialize
          @calls = []
          @unwinds = []
        end

        def log_call(path:, **) = @calls << path.frame[1]
        def log_unwind(**fields) = @unwinds << fields
        def log_entry(**) = nil
        def log_return(**) = nil
        def log_kwargs(**) = nil
        def log_answered(**) = nil
      end

      RSpec.shared_context "with a recorded program that raises" do
        let(:logger) { UnwindLogger.new }
        let(:told) { [] }
        let(:telling_error) do
          heard = told
          Class.new(StandardError) do
            %i[backtrace backtrace_locations set_backtrace exception message detailed_message full_message to_s
               inspect cause == equal? nil? respond_to?].each do |name|
              define_method(name) do |*args, **options|
                heard << [name, *args.grep(Symbol)]
                super(*args, **options)
              end
            end
          end
        end

        let(:body) do
          <<~RUBY
            def fail_with(error) = raise(error)
            def through(error) = fail_with(error)
            def outermost(error) = through(error)
            define_method("fail with") { |error| raise error }

            def after_another(error)
              raise "earlier"
            rescue RuntimeError
              fail_with(error)
            end

            def raised_again(error)
              raise error
            rescue StandardError => rescued
              fail_with(rescued)
            end

            def thrown = throw(:out)
            def broken = [1].each { break }
          RUBY
        end

        around do |example|
          Dir.mktmpdir do |dir|
            @recorded_dir = File.join(File.realpath(dir), "recorded")
            @bare_dir = File.join(File.realpath(dir), "bare")
            example.run
          end
        end

        before do
          Trace.start(logger: logger, inclusion: Inclusion.new(included: [@recorded_dir]),
                      capture: Capture.new(mechanism: mechanism, tier: tier))
        end

        after { Trace.stop }

        def load_fixture(directory)
          name = "Untouched#{SecureRandom.hex(6)}"
          FileUtils.mkdir_p(directory)
          path = File.join(directory, "#{name.downcase}.rb")
          File.write(path, "class #{name}\n#{body}\nend\n")
          load path
          Object.const_get(name).new
        end

        def heard_during(&scenario)
          told.clear
          raises = 0
          counting = TracePoint.new(:raise) { raises += 1 }
          counting.enable { ended(&scenario) }
          [told.dup, raises]
        end

        def ended(&)
          catch(:out, &)
        rescue StandardError
          nil
        end

        def heard_by(directory, name)
          object = load_fixture(directory)
          error = telling_error.new("boom")
          heard_during { object.public_send(name, error) }
        end
      end

      RSpec.shared_examples "leaving an exception as the program raised it" do
        include_context "with a recorded program that raises"

        [:fail_with, :outermost, :after_another, :raised_again, "fail with"].each do |name|
          it "sends an exception leaving #{name.inspect} only what the program sent it" do
            bare = heard_by(@bare_dir, name)

            expect(heard_by(@recorded_dir, name)).to eq bare
            expect(logger.calls).to include(name.to_sym)
          end
        end
      end

      RSpec.shared_examples "keeping what a raise is recorded for" do
        let(:tier) { 4 }
        let(:raising_line) { body.lines.index { |line| line.include?("def fail_with") } + 2 }

        def unwound(name, *)
          object = load_fixture(@recorded_dir)
          ended { object.public_send(name, *) }
          logger.unwinds
        end

        it "still writes each call the exception left its class and where it was raised" do
          rows = unwound(:outermost, telling_error.new("boom"))

          expect(rows.map { |row| row[:exception_class] }).to eq ["StandardError(anonymous)"] * 3
          expect(rows.map { |row| row[:raised_at].last }).to eq [raising_line] * 3
        end

        it "still writes none for a call a throw or a block's break left" do
          expect(unwound(:thrown) + unwound(:broken)).to eq []
        end
      end

      RSpec.describe "Recording" do
        describe "does not send an exception any message the program would not have sent" do
          { native: true, ruby: true, pure: false }.each do |name, extension|
            [1, 3].each do |level|
              context "with the #{name} mechanism at tier #{level}", extension: extension do
                let(:mechanism) { name }
                let(:tier) { level }

                include_examples "leaving an exception as the program raised it"
              end
            end

            context "with the #{name} mechanism at tier 4", extension: extension do
              let(:mechanism) { name }

              include_examples "leaving an exception as the program raised it"
              include_examples "keeping what a raise is recorded for"
            end
          end

          context "when a call raises again the exception being handled where it was called" do
            let(:tier) { 4 }

            def unwound_from_raised_again
              object = load_fixture(@recorded_dir)
              ended { object.raised_again(telling_error.new("boom")) }
              logger.unwinds.size
            end

            include_context "with a recorded program that raises"

            %i[native ruby].each do |name|
              context "with the #{name} mechanism", :extension do
                let(:mechanism) { name }

                it "writes the raise for the call that raised it again and the one that called that" do
                  expect(unwound_from_raised_again).to eq 2
                end
              end
            end

            context "with the pure mechanism" do
              let(:mechanism) { :pure }

              it "writes the raise for the outer call only" do
                expect(unwound_from_raised_again).to eq 1
              end
            end
          end
        end
      end
    end
  end
end
