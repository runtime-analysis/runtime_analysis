# frozen_string_literal: true

require "runtime_analysis"
require "runtime_analysis/query"
require "tmpdir"
require "fileutils"
require "securerandom"

module RuntimeAnalysis
  module Trace
    class Installer
      RSpec.describe Wrapping, :extension,
                     mutant_expression: %w[RuntimeAnalysis::Trace::Installer*
                                           RuntimeAnalysis::Trace::Installer::Wrapping*] do
        around do |example|
          Dir.mktmpdir("ra-wrapping") do |dir|
            @dir = File.realpath(dir)
            example.run
          end
        end

        let(:app) { File.join(@dir, "app") }
        let(:gem) { File.join(@dir, "gems", "shout-1.0") }
        let(:recording) { File.join(@dir, "recording") }
        let(:suffix) { SecureRandom.hex(6) }
        let(:logger) { Native.logger(recording_dir: recording) }
        let(:inclusion) { Inclusion.new(included: [app], gems: { gem => 2 }) }

        before do
          Trace.start(logger: logger, inclusion: inclusion, called: Set[:loud], capture: Capture.new(tier: 2))
          Native.testing.fast_path = true
        end

        after do
          Trace.stop
          Native.testing.fast_path = false
          logger.finish!
        end

        def load_into(directory, source)
          path = File.join(directory, "#{SecureRandom.hex(6)}.rb")
          FileUtils.mkdir_p(directory)
          File.write(path, source)
          load path
        end

        def shop(body)
          load_into(app, "class Shop#{suffix}\n#{body}\nend\n")
          Object.const_get("Shop#{suffix}").new
        end

        def written_by_the_wrapper
          before = Native.stats[:fast]
          yield
          Native.stats[:fast] - before
        end

        def calls_to(name)
          Trace.stop
          logger.finish!
          nodes = Query.load(recording).trees.flat_map(&:nodes)
          nodes.select { |node| node.method_identity.end_with?("##{name}") }
        end

        it "lets the wrapper write a repeated call to one of the app's own methods" do
          shop = shop("  def total(items) = items.sum { |item| price(item) }\n  def price(item) = item.size")

          expect(written_by_the_wrapper { 3.times { shop.total(%w[tea milk]) } }).to be >= 4
        end

        it "sends every call to a method_missing through Ruby, which records the name it was asked for" do
          shop = shop(<<~RUBY)
            def all(names) = names.map { |name| public_send(name) }
            def method_missing(name, *) = name.to_s
            def respond_to_missing?(*) = true
          RUBY

          expect(written_by_the_wrapper { 3.times { shop.all(%i[tea milk]) } }).to eq 0
        end

        it "sends every call to an included gem's method through Ruby, which counts how deep in the gem it is" do
          load_into(gem, "module Shout#{suffix}\n  def self.loud(text) = text.upcase\nend\n")
          shop = shop("  def all(names) = names.map { |name| Shout#{suffix}.loud(name) }")

          expect(written_by_the_wrapper { 3.times { shop.all(%w[tea milk]) } }).to eq 0
        end

        it "writes keywords as the Hash a method with no keyword parameters takes, and as keywords for one with them" do
          shop = shop(<<~RUBY)
            def both(item) = [settings(item, size: 1), options(item, loud: true)]
            def settings(_item, given = {}) = given.size
            def options(_item, loud:) = loud
          RUBY
          fast = written_by_the_wrapper { 3.times { shop.both("tea") } }

          expect(fast).to be >= 4
          expect(calls_to("settings").map { |node| [node.call.args.map(&:klass), node.kwargs] })
            .to eq [[%w[String Hash], nil]] * 3
          expect(calls_to("options").map { |node| [node.call.args.map(&:klass), node.kwargs.kwargs.map(&:name)] })
            .to eq [[%w[String], %w[loud]]] * 3
        end
      end
    end
  end
end
