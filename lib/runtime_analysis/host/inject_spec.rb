# frozen_string_literal: true

require "English"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

module RuntimeAnalysis
  module Host
    RSpec.describe "runtime_analysis/inject" do
      let(:inject) { File.expand_path("../inject.rb", __dir__) }
      let(:recording) { File.join(project, "tmp/runtime_analysis") }
      let(:gem_path) { [*Gem.path, Gem.default_dir].uniq.join(Platform.search_path_separator) }
      let(:environment) do
        { "RUBYOPT" => "-I#{testing_build_root} -r#{inject}", "RUNTIME_ANALYSIS_ROOT" => project,
          "RUNTIME_ANALYSIS_LABEL" => "test", "GEM_PATH" => gem_path }
      end

      around do |example|
        Dir.mktmpdir do |dir|
          @project = dir
          FileUtils.mkdir_p(File.join(dir, "lib"))
          File.write(File.join(dir, "lib/thing.rb"), "class Thing\n  def call = 1\nend\n")
          example.run
        end
      end

      attr_reader :project

      def ruby(script, env = environment)
        Bundler.with_unbundled_env { Open3.capture2e(env, RbConfig.ruby, "-e", script, chdir: project) }
      end

      def manifests
        Dir[File.join(recording, "run.*.json")].map { |file| JSON.parse(File.read(file)) }
      end

      it "records a program that loads the project's code, with nothing added to the project" do
        output, status = ruby('require "./lib/thing"; Thing.new.call')

        expect([output, status.success?]).to eq ["", true]
        expect(manifests).to contain_exactly(include("label" => "test", "tier" => 4))
        expect(Dir[File.join(recording, "query_parameters.json*")]).not_to be_empty
      end

      it "records the Rails environment, which the Railtie fills in too late for a run started this early" do
        ruby('module Rails; def self.env = "staging"; end; require "./lib/thing"')

        expect(manifests).to contain_exactly(include("environment" => "staging"))
      end

      def recorded
        Dir[File.join(recording, "query_parameters.json*")].map { |file| File.read(file) }.join
      end

      it "records what runs as the program exits, which is when Minitest runs the tests" do
        ruby('at_exit { Thing.new.call }; require "./lib/thing"')

        expect(recorded).to include('"call"')
      end

      it "names each RSpec example in the recording" do
        output, = ruby('require "rspec/core"; require "./lib/thing"; ' \
                       'RSpec.describe("Thing") { it("answers") { Thing.new.call } }; exit RSpec::Core::Runner.run([])')

        expect(output).to include("1 example, 0 failures")
        expect(recorded).to include(%([0,0,"-e:1"]\n[5,))
      end

      it "names each Minitest test in the recording" do
        output, = ruby('require "minitest/autorun"; require "./lib/thing"; ' \
                       "class ThingTest < Minitest::Test; def test_call = assert_equal(1, Thing.new.call); end")

        expect(output).to include("1 runs, 1 assertions, 0 failures")
        expect(recorded).to include(%([0,0,"./-e:1"]\n[5,))
      end

      it "names the tests of a Minitest that loads after the project's code, as a Rails test helper has it" do
        output, = ruby('require "./lib/thing"; require "minitest/autorun"; ' \
                       "class ThingTest < Minitest::Test; def test_call = assert_equal(1, Thing.new.call); end")

        expect(output).to include("1 runs, 1 assertions, 0 failures")
        expect(recorded).to include(%([0,0,"./-e:1"]\n[5,))
      end

      it "records a program that has the gem in its bundle and names its Minitest tests itself" do
        bundled = environment.merge("RUBYOPT" => "-I#{Platform.lib} #{environment.fetch("RUBYOPT")}")
        program = 'require "minitest/autorun"; require "runtime_analysis/minitest"; require "./lib/thing"; ' \
                  "class ThingTest < Minitest::Test; def test_call = assert_equal(1, Thing.new.call); end"
        output, = ruby(program, bundled)

        expect(output).to include("1 runs, 1 assertions, 0 failures")
        expect(recorded).to include(%([0,0,"./-e:1"]\n[5,))
      end

      def gem_home_with_a_newer_prism
        home = File.join(project, "gems")
        add_gem(home, "prism", "99.0.0")
        add_gem(home, "pinned", "1.0.0") { |gem| gem.add_dependency("prism", "< 99") }
        environment.merge("GEM_PATH" => [home, gem_path].join(Platform.search_path_separator))
      end

      def add_gem(home, name, version)
        gem = RubyParsing.specification(name, version) { |spec| spec.summary = spec.author = name }
        yield gem if block_given?
        lib = File.join(home, "gems", gem.full_name, "lib")
        FileUtils.mkdir_p([lib, File.join(home, "specifications")])
        File.write(File.join(lib, "#{name}.rb"), "")
        File.write(File.join(home, "specifications", "#{gem.full_name}.gemspec"), gem.to_ruby)
      end

      it "leaves the program to load a gem that wants an older prism than the newest installed" do
        output, status = ruby('require "./lib/thing"; require "pinned"; print Thing.new.call',
                              gem_home_with_a_newer_prism)

        expect([output, status.success?]).to eq ["1", true]
      end

      context "when a Ruby wrapper records a file that reads its caller's frame" do
        let(:through_ruby) { gem_home_with_a_newer_prism.merge("RUNTIME_ANALYSIS_MECHANISM" => "ruby") }
        let(:report) do
          "begin; Locator.fail; rescue => e; wrappers = e.backtrace.grep(/runtime_analysis wrapper/).size; end; " \
            "print [Locator.called_from, wrappers]"
        end

        before do
          File.write(File.join(project, "lib/locator.rb"), <<~RUBY)
            class Locator
              def self.called_from = caller_locations(1, 1).first.path
              def self.fail = raise("as asked")
            end
          RUBY
        end

        it "chooses no prism for the program, and keeps the C wrapper in front of every method of the file" do
          output, status = ruby(%(require "./lib/locator"; #{report}; require "pinned"), through_ruby)

          expect([output, status.success?]).to eq [%(["-e", 0]), true]
        end

        it "reads the file with the prism the program has loaded, and wraps in Ruby what does not read its caller" do
          loaded = %(gem "prism", "< 99"; require "prism"; require "./lib/locator"; #{report})
          output, status = ruby(loaded, through_ruby)

          expect([output, status.success?]).to eq [%(["-e", 1]), true]
        end
      end

      it "loads nothing of the gem until a class of the project opens" do
        output, = ruby('print [defined?(JSON), defined?(RuntimeAnalysis.start!)].inspect; require "./lib/thing"')

        expect(output).to eq "[nil, nil]"
        expect(manifests.size).to eq 1
      end

      it "leaves a program that opens no class of the project alone" do
        ruby("class Elsewhere; end")

        expect(Dir.exist?(recording)).to be false
      end

      it "records in adaptive mode when the environment asks for it" do
        ruby('require "./lib/thing"; 200.times { Thing.new.call }',
             environment.merge("RUNTIME_ANALYSIS_ADAPTIVE" => "1"))

        expect(recorded.lines.count { |row| row.start_with?("[7,") }).to be_between(1, 10)
      end

      it "records through a wrapper written in Ruby when the environment asks for it" do
        output, = ruby('require "./lib/thing"; print Thing.new.call',
                       environment.merge("RUNTIME_ANALYSIS_MECHANISM" => "ruby"))

        expect(output).to eq "1"
        expect(recorded.lines.count { |row| row.start_with?("[7,") }).to be >= 1
      end

      it "does nothing without a project to record" do
        output, status = ruby('require "./lib/thing"; print Thing.new.call',
                              environment.except("RUNTIME_ANALYSIS_ROOT"))

        expect([output, status.success?, Dir.exist?(recording)]).to eq ["1", true, false]
      end

      it "lets the program run when the recorder cannot start" do
        output, status = ruby('require "./lib/thing"; print Thing.new.call',
                              environment.merge("RUNTIME_ANALYSIS_TIER" => "deep"))

        expect(status.success?).to be true
        expect(output).to match(/\Ara: the recorder did not start as it should.*deep.*\n1\z/m)
      end
    end

    require "runtime_analysis/inject"

    RSpec.describe Inject do
      around do |example|
        Dir.mktmpdir do |dir|
          @dir = File.realpath(dir)
          write("project/lib/thing.rb", "class Thing\n  def call = 1\nend\n")
          example.run
        end
      end

      let(:project) { File.join(@dir, "project") }
      let(:recording) { File.join(project, "tmp/runtime_analysis") }
      let(:environment) { { "RUNTIME_ANALYSIS_ROOT" => project, "RUNTIME_ANALYSIS_LABEL" => "test" } }
      let(:lib) { Platform.lib }
      let(:named_for_its_example) { /^\[0,0,"[^"]*inject_spec\.rb:\d+"\]\n\[5,/ }
      let(:finished) { include("sources" => [[end_with("lib/thing.rb"), a_kind_of(String)]]) }

      def write(path, source)
        file = File.join(@dir, path)
        FileUtils.mkdir_p(File.dirname(file))
        File.write(file, source)
        file
      end

      def program(env = environment, &body)
        reader, writer = IO.pipe
        child = fork { run(env, writer, &body) }
        writer.close
        answer = reader.read
        Process.wait(child)
        raise "the program failed: #{said}" unless $CHILD_STATUS.success?

        JSON.parse(answer).first
      end

      def run(env, writer)
        $stderr.reopen(File.join(@dir, "said"), "w")
        %i[@configuration @running @logger].each { |state| RuntimeAnalysis.instance_variable_set(state, nil) }
        described_class.arm(env)
        writer.write(JSON.generate([yield]))
      end

      def said
        File.read(File.join(@dir, "said"))
      end

      def open_class(path, source = nil)
        write(path, source) if source
        load File.join(@dir, path)
      end

      def manifests(dir = recording)
        Dir[File.join(dir, "run.*.json")].map { |file| JSON.parse(File.read(file)) }
      end

      def recorded
        Dir[File.join(recording, "query_parameters.json*")].map { |file| File.read(file) }.join
      end

      def configured
        config = RuntimeAnalysis.configuration
        { "included" => config.included, "recording_dir" => config.recording_dir, "adaptive" => config.adaptive,
          "mechanism" => config.mechanism, "tier" => config.tier, "label" => config.label,
          "record_ivars" => config.record_ivars }
      end

      def watches
        ObjectSpace.each_object(TracePoint).count(&:enabled?)
      end

      def run_an_example
        group = RSpec.describe("Thing") { it("answers") { Thing.new.call } }
        group.examples.first.run(group.new, SpecFramework.null_reporter)
      end

      describe "a program that loads the project's code" do
        it "is recorded from the project's first class, its examples are named and it is finished as it exits" do
          passed = program do
            open_class("elsewhere/early.rb", "class Early; end")
            open_class("project/lib/thing.rb")
            run_an_example
          end

          expect([passed, said]).to eq [true, ""]
          labelled = include("label" => "test", "tier" => 4, "environment" => "test")
          expect(manifests).to contain_exactly(labelled.and(finished))
          expect(recorded).to match(named_for_its_example)
        end

        it "has its app/ and lib/ recorded at the tier that says what was raised, by the C wrapper, every call kept" do
          settings, load_path = program do
            open_class("project/lib/thing.rb")
            [configured, $LOAD_PATH.count(lib)]
          end

          expect(settings).to eq("included" => [File.join(project, "app"), File.join(project, "lib")],
                                 "recording_dir" => recording, "adaptive" => false, "mechanism" => "native",
                                 "tier" => 4, "label" => "test", "record_ivars" => false)
          expect(load_path).to eq 1
        end

        it "has the gem's lib put last on a load path that lacks it, once, for what the recorder requires by name" do
          load_path = program do
            $LOAD_PATH.delete(lib)
            open_class("project/lib/thing.rb")
            [$LOAD_PATH.count(lib), $LOAD_PATH.last]
          end

          expect(load_path).to eq [1, lib]
        end

        it "gets the gem loaded when it has not loaded it, and is recorded" do
          entry = File.join(lib, "runtime_analysis.rb")
          loaded = program do
            Object.send(:remove_const, :RSpec)
            $LOADED_FEATURES.delete(entry)
            open_class("project/lib/thing.rb")
            Thing.new.call
            $LOADED_FEATURES.include?(entry)
          end

          expect([loaded, said]).to eq [true, ""]
          expect(manifests).to contain_exactly(finished)
        end

        it "is recorded as the environment asks: tier, adaptive mode, wrapper, label and where the recording goes" do
          asked = { "RUNTIME_ANALYSIS_ROOT" => project, "RUNTIME_ANALYSIS_TIER" => "calls",
                    "RUNTIME_ANALYSIS_ADAPTIVE" => "1", "RUNTIME_ANALYSIS_MECHANISM" => "ruby",
                    "RUNTIME_ANALYSIS_OUTPUT" => File.join(@dir, "out"), "RUNTIME_ANALYSIS_IVARS" => "1" }
          settings = program(asked) do
            open_class("project/lib/thing.rb")
            configured
          end

          expect(settings).to include("recording_dir" => File.join(@dir, "out"), "adaptive" => true,
                                      "mechanism" => "ruby", "tier" => 1, "label" => nil, "record_ivars" => true)
          expect(manifests(File.join(@dir, "out"))).to contain_exactly(include("tier" => 1, "label" => nil))
        end

        it "is given the wrapper the environment names, in this process as in a forked one" do
          config = Trace.configuration

          described_class.capture(config, "RUNTIME_ANALYSIS_MECHANISM" => "ruby")

          expect(config.mechanism).to eq :ruby
        end

        it "is recorded in Ruby alone on a Ruby with no extension, when the environment names no wrapper" do
          mechanism = program do
            stub_const("RUBY_ENGINE", "jruby")
            open_class("project/lib/thing.rb")
            configured.fetch("mechanism")
          end

          expect([mechanism, said]).to eq ["pure", ""]
        end

        it "has the Rails environment in its manifest as a plain string, where Rails has a string of its own kind" do
          plain = program do
            stub_const("Rails", Module.new { def self.env = Class.new(String).new("staging") })
            open_class("project/lib/thing.rb")
            RuntimeAnalysis.configuration.environment.instance_of?(String)
          end

          expect(plain).to be true
          expect(manifests).to contain_exactly(include("environment" => "staging"))
        end

        it "is recorded under the path its project was given by and under the real one, when that path is a link" do
          link = File.join(@dir, "link")
          File.symlink(project, link)
          settings = program(environment.merge("RUNTIME_ANALYSIS_ROOT" => link)) do
            open_class("project/lib/thing.rb")
            configured
          end

          expect(settings).to include(
            "included" => [link, project].flat_map { |root| [File.join(root, "app"), File.join(root, "lib")] },
            "recording_dir" => File.join(link, "tmp/runtime_analysis")
          )
        end
      end

      describe "a program that opens no class of the project" do
        it "is left alone, whatever it loads from outside the project, beside it, from a gem under it or from it" do
          running = program do
            open_class("elsewhere/early.rb", "class Early; end")
            open_class("project-two/lib/beside.rb", "class Beside; end")
            open_class("project/vendor/bundle/gem.rb", "class Vendored; end")
            open_class("project/config/boot.rb", "BOOTED = true")
            RuntimeAnalysis.running?
          end

          expect([running, said, Dir.exist?(recording)]).to eq [false, "", false]
        end

        it "is not watched at all when it was started without a project to record" do
          expect { described_class.arm({}) }.not_to(change { watches })
        end
      end

      describe "the tests of a program" do
        it "are named when their framework loads after the project's code, and the recording is still finished" do
          passed = program do
            framework = Object.send(:remove_const, :RSpec)
            open_class("project/lib/thing.rb")
            Object.const_set(:RSpec, framework)
            open_class("elsewhere/late.rb", "class Late; end")
            run_an_example
          end

          expect([passed, said]).to eq [true, ""]
          expect(recorded).to match(named_for_its_example)
          expect(manifests).to contain_exactly(finished)
        end

        it "are no longer watched for once they are named" do
          left = program do
            open_class("project/lib/thing.rb")
            RuntimeAnalysis.finish!
            watches
          end

          expect(left).to eq watches
        end

        it "are no longer watched for in a program that names them itself" do
          left = program do
            require "runtime_analysis/rspec"
            open_class("project/lib/thing.rb")
            RuntimeAnalysis.finish!
            watches
          end

          expect(left).to eq watches
        end
      end

      describe "a class opening that the watch is told of by a call, as Ruby's own telling is not measured" do
        let(:thing) { File.join(project, "lib/thing.rb") }

        it "starts the recorder at a file of the project, as the environment asks, and names the tests" do
          settled, settings, load_path = program do
            [described_class.settled?([project], environment, thing), configured, $LOAD_PATH.count(lib)]
          end

          expect(settings).to eq("included" => [File.join(project, "app"), File.join(project, "lib")],
                                 "recording_dir" => recording, "adaptive" => false, "mechanism" => "native",
                                 "tier" => 4, "label" => "test", "record_ivars" => false)
          expect([settled, load_path, said]).to eq [true, 1, ""]
          expect(manifests).to contain_exactly(include("label" => "test", "environment" => "test"))
        end

        it "puts the gem's lib last on a load path that lacks it, and takes the Rails environment as a plain string" do
          named, load_path = program do
            $LOAD_PATH.delete(lib)
            stub_const("Rails", Module.new { def self.env = Class.new(String).new("staging") })
            described_class.settled?([project], environment, thing)
            [RuntimeAnalysis.configuration.environment.instance_of?(String), [$LOAD_PATH.count(lib), $LOAD_PATH.last]]
          end

          expect([named, load_path]).to eq [true, [1, lib]]
          expect(manifests).to contain_exactly(include("environment" => "staging"))
        end

        it "starts the recorder and goes on watching for the tests of a program that has loaded no framework yet" do
          settled = program do
            Object.send(:remove_const, :RSpec)
            described_class.settled?([project], environment, thing)
          end

          expect([settled, said, manifests.size]).to eq [false, "", 1]
        end

        it "starts nothing at a file outside the project, beside it or in a gem under it, and goes on watching" do
          elsewhere = [File.join(@dir, "elsewhere/early.rb"), "#{project}-two/lib/beside.rb",
                       File.join(project, "vendor/bundle/gem.rb")]
          allow(described_class).to receive(:record)

          expect(elsewhere.map { |path| described_class.settled?([project], environment, path) }).to eq [nil, nil, nil]
          expect(described_class).not_to have_received(:record)
        end

        it "is settled by a recorder that cannot start, and says why" do
          allow(described_class).to receive(:record).and_raise(LoadError, "no such file -- json")
          settled = nil

          expect { settled = described_class.settled?([project], environment, thing) }
            .to output("ra: the recorder did not start as it should: no such file -- json (LoadError)\n").to_stderr
          expect(settled).to be true
        end

        it "stops watching at the class that settles it, and at none before" do
          watch = instance_double(TracePoint, enable: nil, disable: nil)
          on_class = nil
          allow(TracePoint).to receive(:new).with(:class) { |&told| (on_class = told) && watch }
          allow(described_class).to receive_messages(finish_last_at_exit: nil)
          allow(described_class).to receive(:settled?).with([project], environment, thing).and_return(false, true)
          described_class.arm(environment)

          on_class.call(instance_double(TracePoint, path: thing))
          expect(watch).not_to have_received(:disable)
          on_class.call(instance_double(TracePoint, path: thing))
          expect(watch).to have_received(:disable).once
        end
      end

      describe "a recorder that cannot start" do
        it "says why once, and leaves the program to run unrecorded" do
          answer = program(environment.merge("RUNTIME_ANALYSIS_TIER" => "deep")) do
            open_class("project/lib/thing.rb")
            open_class("project/lib/other.rb", "class Other; end")
            [Thing.new.call, RuntimeAnalysis.running?]
          end

          expect(answer).to eq [1, false]
          expect(said).to start_with("ra: the recorder did not start as it should: tier must be one of ")
            .and end_with(%(not "deep" (ArgumentError)\n))
          expect(said.lines.size).to eq 1
        end

        it "says so of a file it needs that the program's bundle will not load" do
          allow(RuntimeAnalysis).to receive(:start!).and_raise(LoadError, "cannot load such file -- json")

          expect(program { open_class("project/lib/thing.rb") && Thing.new.call }).to eq 1
          expect(said).to eq "ra: the recorder did not start as it should: cannot load such file -- json (LoadError)\n"
        end
      end
    end
  end
end
