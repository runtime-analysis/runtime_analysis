# frozen_string_literal: true

require "tmpdir"
require "securerandom"

module RuntimeAnalysis
  module Host
    RSpec.describe "RuntimeAnalysis::Host::Railtie", :rails,
                   mutant_expression: %w[RuntimeAnalysis::Host::Railtie*
                                         RuntimeAnalysis::Host::ControllerEntryPoint*] do
      let(:middleware) { [] }
      let(:app) do
        stack = middleware
        Struct.new(:config).new(Struct.new(:middleware).new(stack))
      end

      def boot
        Railtie.boot(app)
      end

      before do
        RuntimeAnalysis.instance_variable_set(:@configuration, nil)
        ActiveSupport.load_hooks.clear
        ActiveSupport::Reloader.callbacks.each_value(&:clear)
      end

      it "is loaded with the gem in a Rails app" do
        expect(Railtie.superclass).to eq Rails::Railtie
      end

      describe "the environment of a recording" do
        it "is the Rails environment" do
          boot

          expect(RuntimeAnalysis.configuration.environment).to eq "shape"
        end

        it "stays what the app's own configuration named" do
          RuntimeAnalysis.configure { |config| config.environment = "staging-eu" }
          boot

          expect(RuntimeAnalysis.configuration.environment).to eq "staging-eu"
        end
      end

      describe "the middleware stack" do
        it "is left alone when every call is recorded" do
          boot

          expect(middleware).to be_empty
        end

        it "gets the request middleware first in errors-only recording, with the naming left to the controller" do
          RuntimeAnalysis.configure { |config| config.errors_only = true }
          middleware << :an_error_tracker
          app.config.middleware.define_singleton_method(:insert) do |at, *entry, **options|
            super(at, [*entry, options])
          end
          boot

          expect(middleware).to eq [[Middleware, { entry_point: false }], :an_error_tracker]
        end
      end

      describe "a controller action" do
        let(:controller) do
          Class.new do
            def self.name = "DashboardController"
            def self.around_action(&block) = (@around = block)

            def self.process(method, path)
              controller = new(method, path)
              @around.call(controller, -> { controller.show })
            end

            attr_reader :request, :action_name

            def initialize(method, path)
              @request = Struct.new(:verb, :path) { def method = verb }.new(method, path)
              @action_name = "show"
            end

            def show = [RuntimeAnalysis.entry_point, RuntimeAnalysis.inner_entry]
          end
        end

        before do
          boot
          ActiveSupport.run_load_hooks(:action_controller, controller)
        end

        it "is the entry point of the call trees it makes, named for the request and the action" do
          expect(controller.process("GET", "/dashboard")).to eq ["GET /dashboard (DashboardController#show)", nil]
          expect(RuntimeAnalysis.entry_point).to be_nil
        end

        it "keeps the name of the spec example that made the request, with its own beside it" do
          named = RuntimeAnalysis.with_entry_point("spec/requests/dashboard_spec.rb:4") do
            controller.process("GET", "/dashboard")
          end

          expect(named).to eq ["spec/requests/dashboard_spec.rb:4", "GET /dashboard (DashboardController#show)"]
        end
      end

      describe "a job" do
        it "is a request from the start of perform_now to its end, named for the job" do
          job = Class.new do
            def self.name = "RenewalJob"
            def perform_now = RuntimeAnalysis.entry_point
          end
          boot
          ActiveSupport.run_load_hooks(:active_job, job)

          expect(job.new.perform_now).to eq "RenewalJob#perform"
        end

        it "is named beside the spec example that ran it" do
          job = Class.new do
            def self.name = "RenewalJob"
            def perform_now = [RuntimeAnalysis.entry_point, RuntimeAnalysis.inner_entry]
          end
          boot
          ActiveSupport.run_load_hooks(:active_job, job)

          expect(RuntimeAnalysis.with_entry_point("spec/jobs/renewal_job_spec.rb:4") { job.new.perform_now })
            .to eq ["spec/jobs/renewal_job_spec.rb:4", "RenewalJob#perform"]
        end
      end

      describe "what the app declares" do
        before { allow(Declared).to receive(:write_at_exit) }

        it "is written as the app exits" do
          boot

          expect(Declared).to have_received(:write_at_exit).with(app)
        end

        it "is not written by a test run, which would pay for it every time and has no traffic to set it beside" do
          allow(Rails).to receive(:env).and_return("test")

          boot

          expect(Declared).not_to have_received(:write_at_exit)
        end
      end

      describe "a reload" do
        let(:calls) { [] }
        let(:logger) do
          heard = calls
          Class.new do
            define_method(:log_call) { |path:, **| heard << path.frame[1] }
            def log_entry(**) = nil
          end.new
        end

        around do |example|
          Dir.mktmpdir do |dir|
            @dir = File.realpath(dir)
            example.run
          end
        end

        before do
          configuration = Trace.configuration
          configuration.included = [@dir]
          Trace.start(logger: logger, inclusion: configuration.inclusion)
        end

        after { Trace.stop }

        def load_class
          name = "Reloaded#{SecureRandom.hex(6)}"
          path = File.join(@dir, "#{name.downcase}.rb")
          File.write(path, "class #{name}\n  def greet = :hello\nend\n")
          load path
          Object.const_get(name)
        end

        it "leaves the classes it loads unwrapped until it has finished, and wraps them then" do
          boot
          reloaded = nil
          ActiveSupport::Reloader.reload do
            reloaded = load_class
            reloaded.new.greet
          end

          expect(calls).to be_empty
          expect(reloaded.new.greet).to eq :hello
          expect(calls).to eq [:greet]
        end

        it "is not listened for in a Rails that has no reloader" do
          hide_const("ActiveSupport::Reloader")

          expect { boot }.not_to raise_error
          expect(load_class.new.greet).to eq :hello
          expect(calls).to eq [:greet]
        end
      end
    end
  end
end
