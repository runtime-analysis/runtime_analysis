# frozen_string_literal: true

require "runtime_analysis/ruby_parsing"
require "tempfile"
require "support/errors_only_app"

module RuntimeAnalysis
  module Host
    RSpec.describe "examples/trackers" do
      root = Platform.gem_root
      examples = Dir[File.join(root, "examples/trackers/*.rb")]

      def run_as_a_file(source)
        Tempfile.create(["registering", ".rb"]) do |file|
          file.write(source)
          file.flush
          load file.path
        end
      end

      calls = Class.new(RubyParsing.visitor) do
        attr_reader :found

        def initialize(receiver)
          super()
          @receiver = receiver
          @found = []
        end

        def visit_call_node(node)
          @found << [node.name, node.arguments&.arguments.to_a.size] if node.receiver&.slice == @receiver
          super
        end
      end

      def takes?(method, count)
        required = method.parameters.count { |kind, _| kind == :req }
        positional = method.parameters.count { |kind, _| %i[req opt].include?(kind) }
        most = method.parameters.any? { |kind, _| kind == :rest } ? Platform.unbounded : positional
        (required..most).cover?(count)
      end

      def fences(path)
        File.read(path).scan(/^```ruby\n(.*?)^```$/m).flatten
      end

      it "is in the packaged gem, where the changelog sends a reader for it" do
        packaged = RubyParsing.specification_at(File.join(root, "runtime_analysis.gemspec")).files

        expect(packaged).to include("examples/trackers/sentry.rb", "examples/trackers/honeybadger.rb",
                                    "examples/trackers/PROMPT.md")
      end

      it "has one for Sentry and one for Honeybadger" do
        expect(examples.map { |path| File.basename(path) }).to contain_exactly("sentry.rb", "honeybadger.rb")
      end

      examples.each do |path|
        describe File.basename(path) do
          let(:tree) { RubyParsing.tree_of_file(path) }

          def called_on(receiver, calls)
            calls.new(receiver).tap { |visitor| tree.accept(visitor) }.found
          end

          it "parses" do
            expect(RubyParsing.errors_in(File.read(path))).to be_empty
          end

          it "calls only what the gem has, with the arguments it takes" do
            made = called_on("RuntimeAnalysis", calls)

            expect(made.map(&:first)).to include(:configure, :reported, :start!)
            made.each do |name, count|
              expect(RuntimeAnalysis).to respond_to(name)
              expect(takes?(RuntimeAnalysis.method(name), count)).to be(true), "#{name} does not take #{count}"
            end
          end

          it "sets only settings the configuration has" do
            set = called_on("c", calls).map(&:first)

            expect(set).to contain_exactly(:errors_only=, :error_signal=)
            expect(Trace.configuration).to respond_to(*set)
          end
        end
      end

      describe "the processor sentry.rb gives Sentry" do
        let(:processor) do
          given = []
          sentry = Module.new { define_singleton_method(:add_global_event_processor) { |&block| given << block } }
          stub_const("Sentry", sentry)
          registering = RubyParsing.tree_of_file(File.join(root, "examples/trackers/sentry.rb")).statements.body
                                   .find { |node| node.slice.start_with?("Sentry.add_global_event_processor") }
          run_as_a_file(registering.slice)
          given.fetch(0)
        end
        let(:event) { Struct.new(:contexts, :tags).new({}, {}) }

        it "hands back the event untouched for a hint that carries no exception" do
          expect(processor.call(event, {})).to equal event
          expect(event.to_a).to eq [{}, {}]
        end

        it "hands back the event for a hint that is no Hash, which costs Sentry the event if it raises" do
          expect([nil, "a message", []].map { |hint| processor.call(event, hint) }).to all equal(event)
        end

        it "hands back the event for an exception nothing is recording" do
          expect(processor.call(event, { exception: NoMethodError.new("undefined method 'upcase' for nil") }))
            .to equal event
          expect(event.to_a).to eq [{}, {}]
        end
      end

      describe "the hook honeybadger.rb gives Honeybadger" do
        include ErrorsOnlyApp

        let(:hook) do
          given = []
          config = Object.new
          config.define_singleton_method(:before_notify) { |&block| given << block }
          stub_const("Honeybadger", Module.new { define_singleton_method(:configure) { |&block| block.call(config) } })
          registering = RubyParsing.tree_of_file(File.join(root, "examples/trackers/honeybadger.rb")).statements.body
                                   .find { |node| node.slice.start_with?("Honeybadger.configure") }
          run_as_a_file(registering.slice)
          given.fetch(0)
        end
        let(:notice) { Struct.new(:exception, :context, :ignored) { def ignore? = ignored } }

        before { start_recording(signal: :tracker) }

        def notified(context, ignored: false)
          sent = nil
          get(stack, "/handled", "report" => ->(error) { hook.call(sent = notice.new(error, context, ignored)) })
          sent
        end

        it "puts where the nil came from in the notice's context, under what the app put there" do
          sent = notified({ account: 7, nil_origin: "the app's own" })

          expect(sent.context).to eq(account: 7, nil_origin: "the app's own")
          expect(notified({ account: 7 }).context)
            .to include(account: 7, nil_origin: a_hash_including(called: "upcase"))
        end

        it "makes a context of it for a notice that has none" do
          expect(notified(nil).context).to match(nil_origin: a_hash_including(called: "upcase"))
        end

        it "leaves a context that is no Hash as it is, and counts no fault of the block's" do
          expect { expect(["a message", [1]].map { |context| notified(context).context }).to eq ["a message", [1]] }
            .not_to output.to_stderr
          expect(RuntimeAnalysis.stats).to include(hook_errors: 0)
          expect(kept_requests).to eq ["GET /handled"]
        end

        it "keeps nothing for a notice Honeybadger will ignore" do
          notified({}, ignored: true)

          expect(segments).to be_empty
        end
      end

      { "README.md" => 1, "examples/trackers/PROMPT.md" => 2 }.each do |document, count|
        it "is quoted as it is in #{document}" do
          sources = examples.map { |path| File.read(path) }
          quoted = fences(File.join(root, document)).grep(/^(Sentry|Honeybadger)\./)

          expect(quoted.size).to eq count
          expect(quoted).to all(satisfy { |fence| sources.any? { |source| source.include?(fence) } })
        end
      end
    end
  end
end
