# frozen_string_literal: true

require "runtime_analysis"
require "runtime_analysis/query"
require "tmpdir"
require "fileutils"
require "json"

module RuntimeAnalysis
  module Trace
    class Recorder
      RSpec.describe "recording the values of probed methods",
                     mutant_expression: %w[RuntimeAnalysis::Trace::Recorder* RuntimeAnalysis::Trace::Installer*
                                           RuntimeAnalysis::Trace::Installer::Wrapping*
                                           RuntimeAnalysis::Trace::Mechanism* RuntimeAnalysis::Native::CallSiteLogger*
                                           RuntimeAnalysis::Recording::RubySink*] do
        let(:value_row) { Recording.opcode(:value) }
        let(:call_row) { Recording.opcode(:call) }
        let(:return_row) { Recording.opcode(:return) }
        let(:receiver) { 0 }
        let(:positional) { 1 }
        let(:keyword) { 2 }
        let(:returned) { 3 }

        around do |example|
          Dir.mktmpdir("ra-probe") do |dir|
            @dir = File.realpath(dir)
            example.run
          end
        end

        let(:app) { File.join(@dir, "app") }
        let(:recording) { File.join(@dir, "recording") }
        let(:probe) do
          %w[ProbeShop#price ProbeShop.tax ProbeShop#options ProbeShop#settings ProbeShop#failing ProbeShop#tagged
             ProbeShop#stock ProbeShop#many]
        end

        before do
          FileUtils.mkdir_p(app)
          File.write(File.join(app, "probe_shop.rb"), <<~RUBY)
            class ProbeShop
              def self.tax(rate) = rate * 2
              def price(item, quantity) = item.size * quantity
              def lookup(item) = item.size
              def options(item, loud: false) = loud ? item.upcase : item
              def settings(item, given = {}) = given.size
              def failing(item) = raise(ArgumentError, item)
              def guarded = (failing("no") rescue lookup("recovered"))
              def batch(item) = Array.new(3) { lookup(item) + price(item, 1) }
              def tagged(item, **rest) = rest.size
              def stock = 3
              def many(*items) = items.size
            def note(item, extra = nil) = [item, extra]
            def shout(text) = ProbeShout.loud(text)
              def explode(item) = options(item, loud: true).then { raise ArgumentError, item }
            end
          RUBY
        end

        after do
          RuntimeAnalysis.finish! if RuntimeAnalysis.running?
          Native.testing.fast_path = false if Native.loaded?
          Object.send(:remove_const, :ProbeShop) if Object.const_defined?(:ProbeShop)
          RuntimeAnalysis.instance_variable_set(:@configuration, nil)
        end

        def record(mechanism:, tier:, into: recording, **settings)
          RuntimeAnalysis.instance_variable_set(:@configuration, nil)
          RuntimeAnalysis.configure do |c|
            c.included = [app]
            c.recording_dir = into
            c.errors_only = settings.fetch(:errors_only, false)
            c.tier = tier
            c.mechanism = mechanism
            c.probe = settings.fetch(:probed, probe)
            c.include_gems(*settings.fetch(:gems, []))
          end
          RuntimeAnalysis.start!
          load File.join(app, "probe_shop.rb")
          yield ProbeShop.new
          RuntimeAnalysis.finish!
          Object.send(:remove_const, :ProbeShop)
          rows(into)
        end

        def wrapper_parameters(klass, name)
          wrapper = Module.instance_method(:instance_method).super_method.bind_call(klass.ancestors.first, name)
          UnboundMethod.instance_method(:parameters).super_method.bind_call(wrapper)
        end

        def rows(into)
          Dir[File.join(into, "query_parameters.json*")].sort.flat_map { |file| File.readlines(file) }
                                                        .map { |line| JSON.parse(line) }
        end

        def values(rows) = rows.select { |row| row.first == value_row }

        def strings(rows)
          rows.select { |row| row.first == Recording.opcode(:dict) }.to_h { |_, id, text| [id, text] }
        end

        def roles(rows) = values(rows).map { |row| row[3, 3] }

        shared_examples "values of probed calls" do |mechanism|
          [1, 3].each do |tier|
            context "at tier #{tier}" do
              it "writes the receiver, each argument and the return of a probed instance method" do
                written = record(mechanism: mechanism, tier: tier) { |shop| shop.price("tea", 2) }

                expect(roles(written)).to eq([[receiver, 0, 0], [positional, 0, 1], [positional, 1, 1],
                                              [returned, 0, 1]])
              end

              it "writes the receiver's object id and each small value's print" do
                shop = nil
                written = record(mechanism: mechanism, tier: tier) { |made| (shop = made).price("tea", 2) }
                printed = ["tea", 2, 6].map { |value| Fingerprint.of(value).last }

                expect(values(written).map(&:last)).to eq([shop.object_id, *printed])
              end

              it "writes at most 16 positional arguments" do
                written = record(mechanism: mechanism, tier: tier) { |shop| shop.many(*1..17) }

                expect(roles(written).count { |role, _, _| role == positional }).to eq(16)
              end

              it "prints a keyword's value" do
                written = record(mechanism: mechanism, tier: tier) { |shop| shop.options("tea", loud: true) }
                named = values(written).find { |row| row[3] == keyword }

                expect(named.last).to eq(Fingerprint.of(true).last)
              end

              it "writes the rows on the step of the call they belong to" do
                written = record(mechanism: mechanism, tier: tier) { |shop| shop.price("tea", 2) }
                call = written.find { |row| row.first == call_row }

                expect(values(written).map { |row| row[1, 2] }.uniq).to eq([call[1, 2]])
              end

              it "writes a probed class method" do
                written = record(mechanism: mechanism, tier: tier) { ProbeShop.tax(4) }

                expect(roles(written)).to eq([[receiver, 0, 0], [positional, 0, 1], [returned, 0, 1]])
              end

              it "writes the receiver and the return of a probed method that takes nothing" do
                written = record(mechanism: mechanism, tier: tier, &:stock)

                expect(roles(written)).to eq([[receiver, 0, 0], [returned, 0, 1]])
              end

              it "names a keyword by its interned name" do
                written = record(mechanism: mechanism, tier: tier) { |shop| shop.options("tea", loud: true) }
                named = values(written).find { |row| row[3] == keyword }

                expect(strings(written).fetch(named[4])).to eq("loud")
              end

              it "takes keywords handed to a method without keyword parameters as one more argument" do
                written = record(mechanism: mechanism, tier: tier) { |shop| shop.settings("tea", size: 1) }

                expect(roles(written)).to eq([[receiver, 0, 0], [positional, 0, 1], [positional, 1, 0],
                                              [returned, 0, 1]])
              end

              it "writes no return value for a call that raises, and goes on recording the tree" do
                written = record(mechanism: mechanism, tier: tier, &:guarded)

                expect(roles(written)).to eq([[receiver, 0, 0], [positional, 0, 1]])
                expect(written.count { |row| row.first == call_row }).to eq(3)
              end

              it "gives equal Strings the same print, and the receiver its identity" do
                written = record(mechanism: mechanism, tier: tier) do |shop|
                  shop.price(+"tea", 1)
                  shop.price(+"tea", 1)
                end
                prints = values(written).group_by { |row| row[3] }.transform_values { |rows| rows.map(&:last) }

                expect(prints.fetch(positional).values_at(0, 2)).to eq(prints.fetch(positional).values_at(0, 0))
                expect(prints.fetch(receiver).uniq.size).to eq(1)
              end

              it "leaves out a keyword that is not a Symbol" do
                written = record(mechanism: mechanism, tier: tier) { |shop| shop.tagged("tea", "odd" => 1, even: 2) }
                named = values(written).select { |row| row[3] == keyword }

                expect(named.map { |row| strings(written).fetch(row[4]) }).to eq(["even"])
              end

              it "carries on the call of a String whose own methods raise" do
                hostile = Class.new(String) do
                  def hash = raise("hash was sent")
                  def bytesize = raise("bytesize was sent")
                end
                answer = nil
                written = record(mechanism: mechanism, tier: tier) { |shop| answer = shop.price(hostile.new("tea"), 2) }

                expect([answer, roles(written)[1]]).to eq([6, [positional, 0, 1]])
              end

              it "writes the same rows for a probe that names no recorded method as for none" do
                without = record(mechanism: mechanism, tier: tier, probed: nil) { |shop| shop.lookup("tea") }
                named = record(mechanism: mechanism, tier: tier, probed: ["Nowhere#else"],
                               into: "#{recording}-probed") do |shop|
                  shop.lookup("tea")
                end

                expect(named.map(&:first)).to eq(without.map(&:first))
              end

              it "writes nothing for a method nobody probed" do
                written = record(mechanism: mechanism, tier: tier) { |shop| shop.lookup("tea") }

                expect(values(written)).to be_empty
              end

              it "writes no value rows at all when there is no probe" do
                written = record(mechanism: mechanism, tier: tier, probed: nil) { |shop| shop.price("tea", 2) }

                expect(values(written)).to be_empty
              end
            end
          end

          it "adds no return row at tier 1 for a probed call" do
            written = record(mechanism: mechanism, tier: 1) { |shop| shop.price("tea", 2) }

            expect(written.count { |row| row.first == return_row }).to eq(0)
          end

          it "names a keyword by the id its keywords row gives the name" do
            written = record(mechanism: mechanism, tier: 3) { |shop| shop.options("tea", loud: true) }
            named = values(written).find { |row| row[3] == keyword }
            keywords = written.find { |row| row.first == Recording.opcode(:kwargs) }

            expect(named[4]).to eq(keywords[5])
          end

          it "adds no return row at tier 2 for a probed call" do
            written = record(mechanism: mechanism, tier: 2) { |shop| shop.price("tea", 2) }

            expect(written.count { |row| row.first == return_row }).to eq(0)
          end

          it "writes the return row and the returned value of a probed call at tier 4" do
            written = record(mechanism: mechanism, tier: 4) { |shop| shop.price("tea", 2) }

            expect([written.count { |row| row.first == return_row }, roles(written).last]).to eq([1, [returned, 0, 1]])
          end

          it "writes the return row of a probed call at tier 3 as before" do
            written = record(mechanism: mechanism, tier: 3) { |shop| shop.price("tea", 2) }
            returns = written.select { |row| row.first == return_row }

            expect(returns.map { |row| strings(written).fetch(row[3]) }).to eq(["Integer"])
          end

          it "is read back by the gem's own reader, which passes over the value rows" do
            record(mechanism: mechanism, tier: 3) { |shop| shop.price("tea", 2) }

            expect(Query.load(recording).trees.flat_map(&:nodes).size).to eq(1)
          end

          it "probes the methods RUNTIME_ANALYSIS_PROBE names when the app configures itself and leaves probe out" do
            stub_const("ENV", ENV.to_h.merge("RUNTIME_ANALYSIS_PROBE" => "ProbeShop#price, ProbeShop.tax"))
            RuntimeAnalysis.instance_variable_set(:@configuration, nil)
            RuntimeAnalysis.configure do |c|
              c.included = [app]
              c.recording_dir = recording
              c.mechanism = mechanism
            end
            RuntimeAnalysis.start!
            load File.join(app, "probe_shop.rb")
            ProbeShop.new.price("tea", 2)
            RuntimeAnalysis.finish!

            expect(roles(rows(recording)).map(&:first)).to eq([receiver, positional, positional, returned])
          end

          it "probes every recorded method for *" do
            written = record(mechanism: mechanism, tier: 1, probed: ["*"]) { |shop| shop.lookup("tea") }

            expect(roles(written)).to eq([[receiver, 0, 0], [positional, 0, 1], [returned, 0, 1]])
          end
        end

        context "through the native wrapper", :extension do
          include_examples "values of probed calls", :native

          it "still records an unprobed method the fast way, and every call of a probed one with its values" do
            written = record(mechanism: :native, tier: 3) do |shop|
              Native.testing.fast_path = true
              before = Native.stats[:fast]
              shop.batch("tea")
              @fast = Native.stats[:fast] - before
            end

            expect([@fast, values(written).count { |row| row[3] == receiver }]).to eq([2, 3])
          end

          it "hands Ruby a probed call's arguments at tier 1, and an unprobed one's not at all" do
            allow(Trace).to receive(:record_before_native).and_call_original
            record(mechanism: :native, tier: 1) do |shop|
              shop.lookup("tea")
              shop.price("tea", 2)
            end

            expect(Trace).to have_received(:record_before_native).with(anything, anything, nil, nil)
            expect(Trace).to have_received(:record_before_native).with(anything, anything, ["tea", 2], nil)
          end

          it "writes no values for a gem's method that nobody probed" do
            gem_dir = File.join(@dir, "gems", "shout-1.0")
            FileUtils.mkdir_p(gem_dir)
            File.write(File.join(gem_dir, "shout.rb"), "module ProbeShout\n  def self.loud(text) = text.upcase\nend\n")
            shout = instance_double("Gem::Specification", full_gem_path: gem_dir)
            allow(Gem).to receive(:loaded_specs).and_return(Gem.loaded_specs.merge("shout" => shout))
            written = record(mechanism: :native, tier: 3, gems: ["shout"]) do |shop|
              load File.join(gem_dir, "shout.rb")
              shop.shout("tea")
            end

            expect([written.count { |row| row.first == call_row }, values(written)]).to eq([2, []])
          ensure
            Object.send(:remove_const, :ProbeShout) if Object.const_defined?(:ProbeShout)
          end
        end

        context "with errors-only recording", :extension do
          it "keeps the values of a request it holds, keyword names included" do
            written = record(mechanism: :native, tier: :raises, errors_only: true) do |shop|
              shop.explode("tea")
            rescue ArgumentError
              nil
            end
            named = values(written).find { |row| row[3] == keyword }

            expect(strings(written).fetch(named[4])).to eq("loud")
            expect(roles(written)).to include([returned, 0, 1])
          end
        end

        context "through the Ruby wrapper", :extension do
          include_examples "values of probed calls", :ruby

          it "keeps the plain wrapper for an unprobed method, which takes its arguments as they come" do
            record(mechanism: :ruby, tier: 1) do
              @parameters = %i[note settings].map { |name| wrapper_parameters(ProbeShop, name) }
            end

            expect(@parameters).to eq([[%i[rest *], %i[keyrest **], %i[block &]],
                                       [%i[rest __args], %i[keyrest __kwargs], %i[block &]]])
          end
        end

        context "with no extension" do
          include_examples "values of probed calls", :pure
        end
      end
    end
  end
end
