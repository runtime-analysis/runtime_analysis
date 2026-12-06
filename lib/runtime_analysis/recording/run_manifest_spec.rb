# frozen_string_literal: true

require "tmpdir"
require "json"
require "runtime_analysis/recording/run_manifest"
require "runtime_analysis/trace"

module RuntimeAnalysis
  module Recording
    RSpec.describe RunManifest do
      let(:dir) { Dir.mktmpdir }
      let(:config) do
        Trace.configuration.tap do |c|
          c.recording_dir = dir
          c.environment = "test"
          c.label = "suite"
        end
      end

      after { FileUtils.rm_rf(dir) }

      it "writes one sidecar per process, named by pid, carrying environment and label" do
        described_class.write(config, pid: 4242, now: Time.at(0))

        written = JSON.parse(File.read(File.join(dir, "run.4242.json")))
        expect(written).to include("pid" => 4242, "environment" => "test", "label" => "suite",
                                   "started_at" => "1970-01-01T00:00:00Z")
        expect(written).to include("hostname" => Socket.gethostname)
      end

      it "says whether adaptive recording left out calls it had seen before" do
        described_class.write(config, pid: 5)
        config.adaptive = true
        described_class.write(config, pid: 6)

        expect(described_class.read_all(dir).transform_values(&:adaptive)).to eq(5 => false, 6 => true)
      ensure
        config.adaptive = nil
      end

      it "carries the commit the program ran at" do
        described_class.write(config, pid: 2)

        expect(described_class.read_all(dir)[2].git_sha).to eq IO.popen(%w[git rev-parse HEAD], &:read).chomp
      end

      it "carries no commit for a program outside a git repository" do
        expect { Dir.chdir(dir) { described_class.write(config, pid: 3) } }.not_to output.to_stderr_from_any_process

        expect(described_class.read_all(dir)[3].git_sha).to be_nil
      end

      it "carries no commit where git is not installed" do
        path = ENV.fetch("PATH")
        ENV["PATH"] = dir
        described_class.write(config, pid: 4)

        expect(described_class.read_all(dir)[4].git_sha).to be_nil
      ensure
        ENV["PATH"] = path
      end

      it "writes and pins the manifest of the running process unless it is told another" do
        described_class.write(config)
        described_class.pin(config, [__FILE__])

        pinned = described_class.read_all(dir).transform_values { |run| run.sources.keys }
        expect(pinned).to eq(Process.pid => [__FILE__])
      end

      describe "the methods the run never wrapped" do
        let(:methods) { Array.new(51) { |n| { class: "Lesson", method: :"step_#{n}", class_method: false } } }

        def never_wrapped(pid) = JSON.parse(File.read(File.join(dir, "run.#{pid}.json"))).fetch("never_wrapped")

        it "are counted, and the first fifty listed, in the manifest of the pid given" do
          described_class.write(config, pid: 6)
          described_class.never_wrapped(config, methods, pid: 6)

          expect(never_wrapped(6)).to include("count" => 51)
          expect(never_wrapped(6).fetch("methods").map { |method| method.fetch("method") })
            .to eq((0..49).map { |n| "step_#{n}" })
        end

        it "are added to the manifest of the running process unless it is told another" do
          described_class.write(config)
          described_class.never_wrapped(config, [])

          expect(never_wrapped(Process.pid)).to eq("count" => 0, "methods" => [])
        end
      end

      it "pins nothing, and says nothing, for a run whose manifest cannot be read" do
        File.write(File.join(dir, "run.7.json"), "{")

        expect(described_class.pin(config, [__FILE__], pid: 7)).to be_nil
        expect(Dir.children(dir).to_h { |file| [file, File.read(File.join(dir, file))] }).to eq("run.7.json" => "{")
      end

      it "says nothing where the recording directory is gone" do
        config.recording_dir = File.join(dir, "gone")

        expect(described_class.pin(config, [__FILE__], pid: 6)).to be_nil
        expect(Dir.children(dir)).to eq []
      end

      context "when a process has no manifest, as a worker forked from the one that started recording" do
        it "writes one for it as the parent's was, under its own pid and from now, with what is added" do
          config.tier = 4
          described_class.pin(config, [__FILE__], pid: 6)

          written = JSON.parse(File.read(File.join(dir, "run.6.json")))
          expect(written).to include("pid" => 6, "label" => "suite", "environment" => "test", "tier" => 4,
                                     "hostname" => Socket.gethostname, "sources" => [[__FILE__, a_kind_of(String)]])
          expect(written.fetch("recorder")).to include("format" => Format.meaning)
          expect(Time.iso8601(written.fetch("started_at"))).to be_within(60).of(Time.now)
        end
      end

      describe "the environment" do
        before do
          config.environment = nil
          allow(described_class).to receive(:test_frameworks).and_return([nil, false])
        end

        def written(env = {})
          stub_const("ENV", env)
          described_class.fields(config, 1, Time.at(0)).fetch(:environment)
        end

        it "is the one the host named, whatever the process environment says" do
          config.environment = "staging"

          expect(written("RAILS_ENV" => "production")).to eq "staging"
        end

        it "falls back on RAILS_ENV, then RACK_ENV, then APP_ENV" do
          named = { "APP_ENV" => "app", "RACK_ENV" => "rack", "RAILS_ENV" => "rails" }

          expect([written(named), written(named.except("RAILS_ENV")), written(named.slice("APP_ENV"))])
            .to eq %w[rails rack app]
        end

        it "is test when nothing names one and a test framework is loaded" do
          [[nil, true], ["method", false]].each do |loaded|
            allow(described_class).to receive(:test_frameworks).and_return(loaded)

            expect(written).to eq "test"
          end
        end

        it "takes the process environment over a loaded test framework" do
          allow(described_class).to receive(:test_frameworks).and_return(["method", true])

          expect(written("RACK_ENV" => "development")).to eq "development"
        end

        it "is unknown when nothing names one and no test framework is loaded" do
          expect(written).to be_nil
        end
      end

      it "knows RSpec and Minitest as test frameworks, Minitest only once it could run a test" do
        hide_const("Minitest")
        absent = described_class.test_frameworks
        stub_const("Minitest", Module.new)
        unloaded = described_class.test_frameworks
        stub_const("Minitest::Test", Class.new)

        expect([absent, unloaded, described_class.test_frameworks])
          .to eq [["method", false], ["method", false], ["method", true]]
      end

      it "takes only the top-level Minitest for the test framework" do
        hide_const("Minitest")
        stub_const("#{described_class}::Minitest::Test", Class.new)

        expect(described_class.test_frameworks.last).to be false
      end

      describe "the recorder that wrote it" do
        let(:checkout) { File.join(dir, "checkout") }
        let(:installed) { File.join(checkout, "vendor") }

        def git(*command)
          system("git", "-C", checkout, "-c", "user.name=a", "-c", "user.email=a@b.c", *command, out: Platform.discard)
        end

        before do
          [checkout, installed].each do |gem|
            FileUtils.mkdir_p(gem)
            File.write(File.join(gem, "runtime_analysis.gemspec"), "")
          end
          git("init", "--quiet")
          git("add", "runtime_analysis.gemspec")
          git("commit", "--quiet", "--message", "a gem")
        end

        it "is named by the gem's version and by what its rows mean" do
          described_class.write(config, pid: 2)

          expect(described_class.read_all(dir)[2].recorder).to include(version: VERSION, format: Format.meaning)
        end

        it "carries the gem's own commit when the gem is loaded from its checkout" do
          head = IO.popen(["git", "-C", checkout, "rev-parse", "HEAD"], &:read).chomp

          expect(described_class.recorder(checkout)).to eq(version: VERSION, sha: head, format: Format.meaning)
        end

        it "carries no commit for a gem whose files git does not track, though a repository holds them" do
          expect(described_class.recorder(installed)).to include(sha: nil, version: VERSION)
        end

        it "carries no commit, and says nothing, for a gem installed outside any repository" do
          expect { expect(described_class.recorder(dir).fetch(:sha)).to be_nil }
            .not_to output.to_stderr_from_any_process
        end

        it "looks for the commit where this gem's own gemspec is" do
          allow(described_class).to receive(:git) { |*command| "#{Dir.children(command.fetch(1)).sort.join(",")}\n" }

          expect(described_class.recorder.fetch(:sha)).to include(",lib,", "runtime_analysis.gemspec")
        end
      end

      it "names the methods a probe run looked into, and none for any other run" do
        described_class.write(config, pid: 2)
        config.probe = ["Shop.price"]
        described_class.write(config, pid: 3)

        expect(described_class.read_all(dir).transform_values(&:probe)).to eq(2 => nil, 3 => ["Shop.price"])
      end

      describe "what the run has seen so far" do
        let(:tally) do
          { "trees" => { "spec" => 0, "run" => 2, "unknown" => 1 }, "entry_points" => 1,
            "run_entry_points" => { "GET /books" => 2 }, "entry_points_capped" => false }
        end

        before do
          config.label = "dev"
          described_class.write(config, pid: 6, now: Time.at(0))
        end

        it "is added with the time it was last seen recording, keeping what the manifest said" do
          described_class.seen(config, tally, pid: 6, now: Time.at(90))

          expect(JSON.parse(File.read(File.join(dir, "run.6.json"))))
            .to include(tally, "started_at" => "1970-01-01T00:00:00Z", "ended_at" => "1970-01-01T00:01:30Z",
                               "label" => "dev")
        end

        it "is read back with the run" do
          described_class.seen(config, tally, pid: 6)
          run = described_class.read_all(dir)[6]

          expect([run.trees, run.entry_points, run.run_entry_points, run.entry_points_capped])
            .to eq [{ spec: 0, run: 2, unknown: 1 }, 1, { "GET /books": 2 }, false]
          expect(Time.iso8601(run.ended_at)).to be_within(60).of(Time.now)
        end

        it "takes the counts from whatever answers to_h, as the recorder's tally does" do
          described_class.seen(config, instance_double(Seen, to_h: tally), pid: 6)

          expect(described_class.read_all(dir)[6].entry_points).to eq 1
        end

        it "is added to the manifest of the running process unless it is told another" do
          described_class.write(config)
          described_class.seen(config, tally)

          expect(described_class.read_all(dir)[Process.pid].entry_points).to eq 1
        end

        it "names the environment the host has named since the run started" do
          config.environment = "production"
          described_class.seen(config, tally, pid: 6)

          expect(described_class.read_all(dir)[6].environment).to eq "production"
        end

        it "replaces the manifest in one step, so a reader never finds half of one" do
          allow(File).to receive(:rename).and_raise(Errors.not_permitted)
          described_class.seen(config, tally, pid: 6)

          expect(JSON.parse(File.read(File.join(dir, "run.6.json")))).not_to include("ended_at")
        end

        it "leaves nothing else in the recording directory" do
          described_class.seen(config, tally, pid: 6)

          expect(Dir.children(dir)).to eq ["run.6.json"]
        end

        it "starts a manifest for a process that has none, a forked worker's, and adds to that" do
          described_class.seen(config, tally, pid: 9)

          expect(described_class.read_all(dir)[9].to_h).to include(pid: 9, label: "dev", entry_points: 1)
        end
      end

      it "reads a manifest that says more than this gem knows of, leaving the rest out" do
        File.write(File.join(dir, "run.3.json"), '{"pid":3,"tier":2,"invented_later":true}')

        expect(described_class.read_all(dir)[3].tier).to eq 2
      end

      it "carries the tier, which says whether the run could have recorded an exception" do
        config.tier = 4
        described_class.write(config, pid: 5)

        expect(described_class.read_all(dir)[5].tier).to eq 4
      end

      context "when the run finishes" do
        let(:source) { File.join(dir, "lesson.rb") }

        before do
          File.write(source, "class Lesson; end\n")
          described_class.write(config, pid: 6)
        end

        it "pins each recorded file to the id git gives its content" do
          described_class.pin(config, [source], pid: 6)

          git = IO.popen(["git", "hash-object", source], &:read).strip
          expect(described_class.read_all(dir)[6].sources).to eq(source => git)
        end

        it "pins with SHA-256 for a run in a repository that hashes with it, so git can find the file by its id" do
          repository = File.join(dir, "sha256")
          git = ->(*command) { IO.popen(["git", "-C", repository, *command], &:read).strip }
          system("git", "init", "--quiet", "--object-format=sha256", repository, exception: true)
          git.call("-c", "user.name=Dev", "-c", "user.email=dev@example.com", "commit", "--quiet", "--allow-empty",
                   "--message", "Start")
          Dir.chdir(repository) { described_class.write(config, pid: 7) }
          described_class.pin(config, [source], pid: 7)

          expect(described_class.read_all(dir)[7].sources).to eq(source => git.call("hash-object", source))
        end

        it "pins with SHA-1 onto a manifest that names no commit" do
          File.write(File.join(dir, "run.8.json"), '{"pid":8}')
          described_class.pin(config, [source], pid: 8)

          expect(described_class.read_all(dir)[8].sources).to eq(source => Blob.id(File.binread(source)))
        end

        it "leaves out a file it cannot read" do
          described_class.pin(config, [source, File.join(dir, "gone.rb")], pid: 6)

          expect(described_class.read_all(dir)[6].sources.keys).to eq [source]
        end

        it "keeps what the manifest already said" do
          described_class.pin(config, [source], pid: 6)

          expect(described_class.read_all(dir)[6].label).to eq "suite"
        end
      end

      it "reads a manifest written before files were pinned as pinning none" do
        described_class.write(config, pid: 8)

        expect(described_class.read_all(dir)[8].sources).to eq({})
      end

      it "creates the recording directory when it is missing" do
        config.recording_dir = File.join(dir, "nested", "deeper")
        described_class.write(config, pid: 1)

        expect(File).to exist(File.join(config.recording_dir, "run.1.json"))
      end

      it "reads every manifest in a directory keyed by pid" do
        described_class.write(config, pid: 7)
        described_class.write(config, pid: 9)

        runs = described_class.read_all(dir)
        expect(runs.keys).to contain_exactly(7, 9)
        expect(runs[7].environment).to eq "test"
        expect(runs[9].label).to eq "suite"
      end

      it "builds a run from the fields it is given, leaving the rest unset" do
        run = described_class.run(tier: 4, label: "probe", probe: ["Shop.price"])

        expect([run.tier, run.label, run.probe, run.pid]).to eq [4, "probe", ["Shop.price"], nil]
      end

      it "reads nothing from a directory without manifests" do
        expect(described_class.read_all(dir)).to eq({})
      end
    end
  end
end
