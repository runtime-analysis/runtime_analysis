# frozen_string_literal: true

require "runtime_analysis/query/index/signatures"
require "runtime_analysis/query/index/signatures/rbs"
require "runtime_analysis/query/index/signatures/written"
require "tmpdir"
require "yaml"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Rbs
          RSpec.describe Rbs, mutant_expression: %w[read stamp outside passed_on unbundled unreadable].map { |name|
            "RuntimeAnalysis::Query::Index::Signatures::Rbs##{name}"
          } do
            around do |example|
              Dir.mktmpdir do |dir|
                @root = dir
                example.run
              end
            end

            def write(path, text)
              file = File.join(@root, path)
              FileUtils.mkdir_p(File.dirname(file))
              File.write(file, text)
              file
            end

            before do
              write("sig/school.rbs", <<~RBS)
                module School
                  class Lesson
                    def title: () -> String
                  end
                end
              RBS
            end

            let(:table) { Project.table(@root) }
            let(:not_read) { "runtime_analysis: the RBS files of #{@root} were not read: " }

            def with_env(changes)
              before = changes.to_h { |name, _| [name, ENV.fetch(name, nil)] }
              ENV.update(changes)
              yield
            ensure
              ENV.update(before)
            end

            it "reads the table the project's signatures declare" do
              expect(described_class.read(@root)).to eq table
              expect(table.keys).to eq %w[School School::Lesson]
            end

            it "has nothing for a project with no signatures, and does not open the reader to find out" do
              allow(Project).to receive(:table).and_raise("the reader was opened")

              expect { expect(described_class.read(File.join(@root, "nowhere"))).to eq({}) }.not_to output.to_stderr
            end

            it "stamps every signature file under sig and the collection's lock, in order, with size and time" do
              changed = Time.at(1_700_000_000)
              lock = write("rbs_collection.lock.yaml", "gems: []\n")
              more = write("sig/deep/more.rbs", "class More\nend\n")
              school = File.join(@root, "sig/school.rbs")
              [write("sig/notes.txt", "notes"), write("other.rbs", ""), write("other.yaml", "")]
              [lock, more, school].each { |file| File.utime(changed, changed, file) }

              expect(described_class.stamp(@root))
                .to eq [[lock, 9, changed], [more, 15, changed], [school, File.size(school), changed]]
              expect(described_class.stamp(File.join(@root, "nowhere"))).to eq []
            end

            def outside_rbs_reads_overloads?
              @outside_rbs_reads_overloads ||= Bundler.with_unbundled_env do
                system(RbConfig.ruby, "-e", 'gem "rbs", ">= 3"', err: Platform.discard) ? :yes : :no
              end
              @outside_rbs_reads_overloads == :yes
            end

            def needs_a_second_ruby_that_reads
              skip "the rbs this Ruby has outside the bundle is older than 3" unless outside_rbs_reads_overloads?
            end

            it "reads the table in a second Ruby outside the bundle, which may have no rbs" do
              needs_a_second_ruby_that_reads
              gemfile = write("bundle/Gemfile", "source \"https://rubygems.org\"\n")
              table

              with_env("BUNDLE_GEMFILE" => gemfile, "RUBYOPT" => "-rbundler/setup") do
                expect { expect(described_class.outside(@root)).to eq table }.not_to output.to_stderr
              end
            end

            it "has the second Ruby read the table when the reader will not load here" do
              needs_a_second_ruby_that_reads
              table
              allow(Project).to receive(:table).and_raise(LoadError)

              expect(described_class.read(@root)).to eq table
            end

            context "with no Bundler, where the second Ruby is started as this one was" do
              before { hide_const("Bundler") }

              def outside_with(script)
                with_env("RUBYOPT" => "-r#{write("required.rb", script)}") { described_class.outside(@root) }
              end

              it "passes on what the second Ruby had to say while it read them" do
                table

                expect { expect(outside_with('warn "careful"')).to eq table }.to output("careful\n").to_stderr
              end

              it "reads nothing, and says why by the last line the second Ruby said, when it fails" do
                failing = 'warn "first"; warn "  the reason  "; exit!(1)'

                expect { expect(outside_with(failing)).to eq({}) }.to output("#{not_read}the reason\n").to_stderr
              end

              it "has the second Ruby load this copy of the gem, whatever other one is installed" do
                loaded = %r{/signatures/rbs\.rb\z}
                telling = "at_exit { warn $LOADED_FEATURES.grep(#{loaded.inspect}) }"

                expect { outside_with(telling) }.to output("#{$LOADED_FEATURES.grep(loaded).join}\n").to_stderr
              end

              it "reads nothing when the second Ruby fails without a word" do
                expect { expect(outside_with("exit!(1)")).to eq({}) }.to output("#{not_read}\n").to_stderr
              end
            end

            def read_without_rbs(rubyopt = "")
              script = 'require "runtime_analysis/query/index/signatures/rbs"; require "json"; ' \
                       "print JSON.generate(RuntimeAnalysis::Query::Index::Signatures::Rbs.read(ARGV.fetch(0)).keys)"
              paths = $LOAD_PATH.reject { |dir| dir.match?(%r{/rbs-[\d.]+/}) }.flat_map { |dir| ["-I", dir] }
              names, said, = Open3.capture3({ "RUBYOPT" => rubyopt }, RbConfig.ruby, "--disable-gems", *paths, "-e",
                                            script, @root)
              [JSON.parse(names), said]
            end

            it "has a second Ruby read the table when this one cannot load rbs" do
              expect(read_without_rbs).to eq [table.keys, ""]
            end

            it "passes on what the second Ruby had to say, all the way to the first" do
              write("chatty.rb", "warn \"chatty in \#{Process.pid}\"")
              names, said = read_without_rbs("-r#{File.join(@root, "chatty.rb")}")

              expect(names).to eq table.keys
              expect(said.scan(/chatty in \d+/).uniq.size).to eq 2
            end

            it "has nothing, and says which file is wrong, when the files cannot be read" do
              write("sig/broken.rbs", "class Broken\n  def oops: (\nend\n")

              expect { expect(described_class.read(@root)).to eq({}) }
                .to output(/\A#{Regexp.escape(not_read)}\S.*broken\.rbs.*\n\z/m).to_stderr
            end
          end
        end
      end
    end
  end
end
