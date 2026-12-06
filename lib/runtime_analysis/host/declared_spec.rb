# frozen_string_literal: true

require "tmpdir"
require "json"
require "fileutils"

module RuntimeAnalysis
  module Host
    RSpec.describe Declared do
      around do |example|
        Dir.mktmpdir do |dir|
          @root = File.realpath(dir)
          example.run
        end
      end

      let(:route) { Struct.new(:verb, :path, :defaults, :internal) }
      let(:pattern) do
        written = Class.new do
          def initialize(path) = @path = path
          def to_s = @path
        end
        Struct.new(:spec) { define_method(:initialize) { |path| super(written.new(path)) } }
      end
      let(:loader) { Struct.new(:loaded) { def eager_load_dir(dir) = loaded << dir }.new([]) }
      let(:drawn) { [] }
      let(:eager) { false }
      let(:app) do
        shape = Struct.new(:routes, :autoloaders, :config, :root)
        shape.new(Struct.new(:routes).new(drawn), Struct.new(:main).new(loader),
                  Struct.new(:eager_load).new(eager), Pathname.new(@root))
      end
      let(:inclusion) { Trace.configuration.tap { |c| c.included = [File.join(@root, "app")] }.inclusion }

      def declared = described_class.of(app, inclusion)

      def get(path, controller, action, verb: "GET", internal: nil)
        route.new(verb, pattern.new("#{path}(.:format)"), { controller: controller, action: action }, internal)
      end

      def framework(name)
        stub_const(name, Class.new do
          def self.action_methods = Set.new(public_instance_methods(false).map(&:to_s))
          def perform = raise(NotImplementedError)
        end)
      end

      def define(name, source)
        path = File.join(@root, "app", "#{name}.rb")
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, source)
        load path
      end

      after do
        Object.constants.grep(/\ADeclared[A-Z]/).each { |name| Object.send(:remove_const, name) }
      end

      describe "the routes" do
        it "are each a verb, a path and the controller and action it reaches, as the routes file wrote them" do
          drawn << get("/dashboard/:student_id", "dashboard", "show")
          drawn << get("/admin/tax_rates/:id", "admin/tax_rates", "destroy", verb: "DELETE")

          expect(declared.fetch(:routes)).to eq [
            ["GET", "/dashboard/:student_id", "dashboard#show"],
            ["DELETE", "/admin/tax_rates/:id", "admin/tax_rates#destroy"]
          ]
        end

        it "leave out the framework's own and those that reach no action" do
          drawn << get("/rails/info", "rails/info", "index", internal: true)
          drawn << route.new("GET", pattern.new("/old"), {}, nil)
          drawn << route.new("GET", pattern.new("/engine"), { controller: "engine" }, nil)
          drawn << route.new("GET", pattern.new("/orphan"), { action: "index" }, nil)

          expect(declared.fetch(:routes)).to eq []
        end

        it "are loaded first by an app that draws them when first asked" do
          routes = drawn
          app.define_singleton_method(:reload_routes_unless_loaded) { routes << :loaded }

          expect { declared }.to change(drawn, :size).by(1)
        end

        it "are left out, and the rest kept, when the app cannot list them" do
          app.define_singleton_method(:routes) { raise NameError, "uninitialized constant Admin" }

          expect(declared).not_to include(:routes)
          expect(declared).to include(:hooks)
        end

        it "are left out when a routes file will not load" do
          app.define_singleton_method(:routes) { raise SyntaxError, "config/routes.rb:3" }

          expect(declared).not_to include(:routes)
        end
      end

      describe "the jobs" do
        it "are the app's classes with a perform of their own, public or not, in name order" do
          Object.const_set(:DeclaredDeliveryJob, Class.new(framework("ActiveJob::Base")) { def perform = nil })
          define("declared_jobs", <<~RUBY)
            class DeclaredApplicationJob < ActiveJob::Base; end
            class DeclaredNightlyJob < DeclaredApplicationJob
              def self.to_s = "a nightly job"
              private def perform = nil
            end
            class DeclaredAuditJob < DeclaredApplicationJob
              def perform = nil
            end
            class DeclaredRenewalJob < DeclaredApplicationJob
              def perform = nil
            end
            Class.new(DeclaredApplicationJob) { def perform = nil }
          RUBY

          expect(declared.fetch(:jobs)).to eq %w[DeclaredAuditJob#perform DeclaredNightlyJob#perform
                                                 DeclaredRenewalJob#perform]
        end

        it "are the app's Sidekiq jobs too, by either name Sidekiq gives the module, each once" do
          sidekiq = Module.new
          stub_const("Sidekiq::Job", sidekiq)
          stub_const("Sidekiq::Worker", sidekiq)
          Object.const_set(:DeclaredGemWorker, Class.new { include sidekiq and def perform = nil })
          define("declared_workers", <<~RUBY)
            class DeclaredHardWorker
              include Sidekiq::Job
              def perform = nil
            end
            class DeclaredIdleWorker
              include Sidekiq::Job
            end
            class DeclaredLedger
              def perform = nil
            end
          RUBY

          expect(declared.fetch(:jobs)).to eq %w[DeclaredHardWorker#perform]
        end

        it "are those of each framework the app has, whichever it lacks" do
          stub_const("Sidekiq::Worker", Module.new)
          define("declared_workers", "class DeclaredOldWorker\n  include Sidekiq::Worker\n  def perform = nil\nend\n")
          framework("ActiveJob::Base")
          define("declared_jobs", "class DeclaredRenewalJob < ActiveJob::Base\n  def perform = nil\nend\n")

          expect(declared.fetch(:jobs)).to eq %w[DeclaredOldWorker#perform DeclaredRenewalJob#perform]
          hide_const("ActiveJob::Base")
          expect(declared.fetch(:jobs)).to eq %w[DeclaredOldWorker#perform]
        end

        it "are not listed for an app without the framework" do
          expect(declared).not_to include(:jobs)
        end
      end

      describe "the mailers and channels" do
        it "are each action of each of the app's classes, in name order" do
          framework("ActionCable::Channel::Base")
          Object.const_set(:DeclaredDeviseMailer, Class.new(framework("ActionMailer::Base")) { def confirmation = nil })
          define("declared_mail", <<~RUBY)
            class DeclaredApplicationMailer < ActionMailer::Base; end
            class DeclaredInvoiceMailer < DeclaredApplicationMailer
              def self.to_s = "an invoice mailer"
              def receipt = nil
              def overdue = nil
            end
            class DeclaredAccountMailer < DeclaredApplicationMailer
              def welcome = nil
            end
            class DeclaredZoneMailer < DeclaredApplicationMailer
              def moved = nil
            end
            class DeclaredRoomChannel < ActionCable::Channel::Base
              def speak = nil
            end
            Class.new(DeclaredApplicationMailer) { def unnamed = nil }
          RUBY

          expect(declared).to include(channels: %w[DeclaredRoomChannel#speak],
                                      mailers: %w[DeclaredAccountMailer#welcome DeclaredInvoiceMailer#overdue
                                                  DeclaredInvoiceMailer#receipt DeclaredZoneMailer#moved])
        end
      end

      describe "the app's own classes" do
        it "are loaded first where the app loads them as they are needed, from the directories it has" do
          FileUtils.mkdir_p(File.join(@root, "app/jobs"))
          FileUtils.mkdir_p(File.join(@root, "app/channels"))

          declared

          expect(loader.loaded).to eq [File.join(@root, "app/jobs"), File.join(@root, "app/channels")]
        end

        context "when the app loaded them all as it started" do
          let(:eager) { true }

          it "are not loaded again" do
            FileUtils.mkdir_p(File.join(@root, "app/jobs"))

            declared

            expect(loader.loaded).to be_empty
          end
        end

        it "are listed as far as they loaded when one of them will not" do
          FileUtils.mkdir_p(File.join(@root, "app/mailers"))
          loader.define_singleton_method(:eager_load_dir) { |_dir| raise NameError, "uninitialized constant Legacy" }
          framework("ActiveJob::Base")
          define("declared_jobs", "class DeclaredRenewalJob < ActiveJob::Base\n  def perform = nil\nend\n")

          expect(declared.fetch(:jobs)).to eq %w[DeclaredRenewalJob#perform]
        end
      end

      describe "the hooks" do
        it "are the app's methods that take the place of one a class outside the app defines" do
          Object.const_set(:DeclaredComponent, Class.new do
            def view_template = nil
            def around_template = nil

            private

            def before_template = nil
          end)
          define("declared_banner", <<~RUBY)
            class DeclaredBanner < DeclaredComponent
              def initialize = super()
              def view_template = :banner
              def title = :banner
              def to_s = "banner"

              private

              def before_template = :banner
            end
          RUBY

          expect(declared.fetch(:hooks)).to eq [
            ["DeclaredBanner#before_template", "DeclaredComponent#before_template"],
            ["DeclaredBanner#to_s", "Kernel#to_s"],
            ["DeclaredBanner#view_template", "DeclaredComponent#view_template"]
          ]
        end

        it "name the class outside the app past a parent the app wrote, and no method of a class outside it" do
          Object.const_set(:DeclaredComponent, Class.new { def view_template = nil })
          Object.const_set(:DeclaredOutside, Class.new(DeclaredComponent) { def view_template = :outside })
          define("declared_banner", "class DeclaredBanner < DeclaredComponent\n  def view_template = :banner\nend\n")
          define("declared_flash", "class DeclaredFlash < DeclaredBanner\n  def view_template = :flash\nend\n")

          expect(declared.fetch(:hooks)).to eq [
            ["DeclaredBanner#view_template", "DeclaredComponent#view_template"],
            ["DeclaredFlash#view_template", "DeclaredComponent#view_template"]
          ]
        end

        it "name the class that defines the method, not one between that only inherits it or has no name" do
          Object.const_set(:DeclaredComponent, Class.new do
            def self.to_s = "a component"
            def view_template = nil

            private

            def before_template = nil
          end)
          Object.const_set(:DeclaredOutside, Class.new(DeclaredComponent) do
            include(Module.new { def view_template = :between })
          end)
          define("declared_banner", <<~RUBY)
            class DeclaredBanner < DeclaredOutside
              def self.to_s = "a banner"
              def view_template = :banner

              private

              def before_template = :banner
            end
          RUBY

          expect(declared.fetch(:hooks)).to eq [
            ["DeclaredBanner#before_template", "DeclaredComponent#before_template"],
            ["DeclaredBanner#view_template", "DeclaredComponent#view_template"]
          ]
        end

        it "leave out a class reached through a name no file gives it" do
          Object.const_set(:DeclaredComponent, Class.new do
            def self.name = equal?(DeclaredComponent) ? "DeclaredOutside::Elsewhere" : super
            def view_template = nil
          end)
          Object.const_set(:DeclaredOutside, Module.new { def self.const_missing(_name) = DeclaredComponent })
          define("declared_banner", "class DeclaredBanner < DeclaredComponent\n  def view_template = :banner\nend\n")

          expect(declared.fetch(:hooks)).to eq [["DeclaredBanner#view_template", "DeclaredOutside::Elsewhere#view_template"]]
        end

        it "are found for a class the recorder has wrapped" do
          Object.const_set(:DeclaredComponent, Class.new { def view_template = nil })
          logger = Class.new do
            def log_call(**) = nil
            def log_entry(**) = nil
          end.new
          Trace.start(logger: logger, inclusion: inclusion)
          define("declared_banner", "class DeclaredBanner < DeclaredComponent\n  def view_template = :banner\nend\n")
          DeclaredBanner.new.view_template

          expect(declared.fetch(:hooks)).to eq [["DeclaredBanner#view_template", "DeclaredComponent#view_template"]]
        ensure
          Trace.stop
        end
      end

      describe "the file beside a run" do
        let(:config) do
          Trace.configuration.tap do |c|
            c.recording_dir = File.join(@root, "rec")
            c.included = [File.join(@root, "app")]
          end
        end

        it "is written for the process whose run it is, named by its pid" do
          FileUtils.mkdir_p(config.recording_dir)
          File.write(File.join(config.recording_dir, "run.4242.json"), "{}")
          drawn << get("/dashboard", "dashboard", "show")

          described_class.write(config, app, pid: 4242)

          written = JSON.parse(File.read(File.join(config.recording_dir, "declared.4242.json")))
          expect(written).to eq("routes" => [["GET", "/dashboard", "dashboard#show"]], "hooks" => [])
        end

        it "is not written by a process that recorded nothing" do
          FileUtils.mkdir_p(config.recording_dir)
          File.write(File.join(config.recording_dir, "run.4242.json"), "{}")

          described_class.write(config, app, pid: 4243)

          expect(Dir.children(config.recording_dir)).to eq ["run.4242.json"]
        end

        it "is named by the pid of the process that writes it" do
          FileUtils.mkdir_p(config.recording_dir)
          File.write(File.join(config.recording_dir, "run.#{Process.pid}.json"), "{}")

          described_class.write(config, app)

          expect(Dir.children(config.recording_dir)).to include("declared.#{Process.pid}.json")
        end
        def exiting
          read, write = IO.pipe
          Process.wait(fork do
            read.close
            $stderr.reopen(write)
            Failsafe.strict = false
            yield
          end)
          write.close
          read.read
        end

        it "is written as the program exits, once asked for, beside a run that started after the asking" do
          FileUtils.mkdir_p(config.recording_dir)
          drawn << get("/dashboard", "dashboard", "show")
          dir = config.recording_dir
          allow(RuntimeAnalysis).to receive(:configuration).and_return(config)

          said = exiting do
            described_class.write_at_exit(app)
            File.write(File.join(dir, "run.#{Process.pid}.json"), "{}")
          end

          expect(Dir.children(dir).grep(/declared/).map { |name| File.read(File.join(dir, name)) })
            .to eq ['{"routes":[["GET","/dashboard","dashboard#show"]],"hooks":[]}']
          expect(said).to eq ""
        end

        it "is the recorder's failure and not the program's when it cannot be written" do
          FileUtils.mkdir_p(config.recording_dir)
          dir = config.recording_dir
          allow(RuntimeAnalysis).to receive(:configuration).and_return(config)

          said = exiting do
            described_class.write_at_exit(app)
            File.write(File.join(dir, "run.#{Process.pid}.json"), "{}")
            FileUtils.mkdir_p(File.join(dir, "declared.#{Process.pid}.json"))
          end

          expect(said).to start_with("runtime_analysis: an error inside the recorder was caught").and end_with(".\n")
          expect(said.lines.size).to eq 1
        end
      end
    end
  end
end
