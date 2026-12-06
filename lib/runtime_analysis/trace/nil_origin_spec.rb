# frozen_string_literal: true

require "runtime_analysis"
require "tmpdir"
require "fileutils"
require "securerandom"

module RuntimeAnalysis
  module Trace
    RSpec.shared_examples "finding where a nil came from" do
      around do |example|
        Dir.mktmpdir do |dir|
          @dir = File.realpath(dir)
          example.run
        end
      end

      let(:space) { "NilFx#{SecureRandom.hex(4)}" }
      let(:logger) { Native.logger(recording_dir: File.join(@dir, "rec"), hold: true) }
      let(:models) do
        {
          "account" => <<~RUBY, "formatter" => <<~RUBY, "report" => <<~RUBY
            class Account
              def display
                nickname
              end

              def nickname
                @nickname
              end

              def plan(code)
                code.upcase
              end

              def label = "account"
              def shown = display
              def handle = @handle

              def chosen
                nickname
                second = handle
                label
                second
              end
            end
          RUBY
            class Formatter
              def shout(text)
                text.upcase
              end

              def self.loud(text) = new.shout(text)
              def pair(first, text) = text.upcase
              def self.louder(text) = loud(text)
            end
          RUBY
            class Report
              def title(account)
                name = account.display
                name.upcase
              end

              def summary(account)
                name = account.nickname
                Formatter.new.shout(name)
              end

              def footer
                @footer.strip
              end

              def legacy(account)
                account.display.downcase
              end

              def twice(account)
                account.display.to_s
                title(account)
              rescue NoMethodError
                summary(account)
              end

              def wrapped(account)
                title(account)
              rescue NoMethodError
                raise ArgumentError, "no title"
              end

              def passed(account) = Formatter.loud(account.nickname)
              def healthy(account) = account.display.to_s
              def missing = no_such_method_here
              def unset = [].first.strip
              def labelled(account) = [account.display, account.label].first.upcase
              def relayed(account) = Formatter.louder(account.nickname)
              def shown(account) = account.shown.upcase
              def fallback(account) = (account.nickname || account.display).upcase
              def chosen(account) = account.chosen.upcase
              def either(account, other) = other ? other.display.downcase : account.nickname.upcase
              def padded(account) = 20.times { account.label }

              def measured(account)
                width = -> { account.nickname }
                account.display.center(width.call.to_i)
              end

              def rounds(account)
                name = nil
                2.times do |round|
                  name = account.display if round.zero?
                  name.upcase if round == 1
                  account.nickname
                end
              end

              def noted(account)
                name = account.nickname
                Formatter.new.shout(name)
              rescue NoMethodError
                account.display
                raise
              end

              def both(account)
                first = begin
                  title(account)
                rescue NoMethodError => e
                  e
                end
                begin
                  summary(account)
                rescue NoMethodError
                  nil
                end
                raise first
              end

              def guarded(account)
                begin
                  missing
                rescue NameError
                  nil
                end
                account.nickname.upcase
              end

              def long(account)
                padded(account)
                title(account)
              end

              def stale(account)
                account.handle
                name = account.nickname
                name.upcase
              end
            end
          RUBY
        }
      end

      before do
        NilOrigin.index = nil
        models.each do |name, source|
          path = File.join(@dir, "app/models/#{name}.rb")
          FileUtils.mkdir_p(File.dirname(path))
          File.write(path, "module #{space}\n#{source}end\n")
        end
        hold = Hold.new(logger: logger, signal: :tracker)
        Trace.start(logger: logger, inclusion: Inclusion.new(included: [File.join(@dir, "app")]),
                    capture: Capture.new(mechanism: mechanism, tier: 4, hold: hold))
        models.each_key { |name| load File.join(@dir, "app/models/#{name}.rb") }
      end

      after do
        Trace.stop
        logger.finish!
      end

      let(:fx) { Object.const_get(space).extend(NamedConstants) }
      let(:report) { fx[:Report].new }
      let(:account) { fx[:Account].new }

      def origin(request = "GET /report")
        Trace.request(request) do
          yield
          nil
        rescue StandardError => e
          Trace.nil_origin(e, root: @dir)
        end
      end

      it "names the method that returned the nil, the method that called on it, and the request" do
        found = origin("GET /title") { report.title(account) }

        expect(found).to include(
          sentence: "`upcase` was called on nil returned by #{space}::Account#nickname (app/models/account.rb:7), " \
                    "in #{space}::Report#title, during GET /title",
          called: "upcase", raised_in: "#{space}::Report#title", raised_at: "app/models/report.rb:5",
          returned_by: "#{space}::Account#nickname", returned_at: "app/models/account.rb:7", request: "GET /title",
          passed_through: ["#{space}::Account#display returned nil", "#{space}::Account#nickname returned nil"]
        )
      end

      it "names files from the directory the program runs in, when it is told of no other" do
        found = Dir.chdir(@dir) do
          Trace.request("GET /title") do
            report.title(account)
          rescue NoMethodError => e
            Trace.nil_origin(e)
          end
        end

        expect(found).to include(raised_at: "app/models/report.rb:5", returned_at: "app/models/account.rb:7")
      end

      it "says which segment the request's rows will be written to" do
        found = origin { report.title(account) }

        expect(found[:segment]).to eq "query_parameters.json.#{Process.pid}.1.0"
        expect(found).not_to include(:rows_left_out)
      end

      it "follows a nil that was handed on as an argument back to the call that returned it" do
        found = origin("GET /summary") { report.summary(account) }

        expect(found[:sentence]).to eq(
          "`upcase` was called on nil returned by #{space}::Account#nickname (app/models/account.rb:7), " \
          "in #{space}::Formatter#shout, during GET /summary"
        )
        expect(found[:passed_through]).to eq ["#{space}::Formatter#shout received nil as argument 1",
                                              "#{space}::Account#nickname returned nil"]
      end

      it "follows an argument through a class method, which it names with a dot" do
        found = origin { report.passed(account) }

        expect(found[:passed_through]).to eq ["#{space}::Formatter#shout received nil as argument 1",
                                              "#{space}::Formatter.loud received nil as argument 1",
                                              "#{space}::Account#nickname returned nil"]
      end

      it "takes the call on the raising line when the method made others that returned nil" do
        found = origin { report.legacy(account) }

        expect(found).to include(called: "downcase", returned_by: "#{space}::Account#nickname",
                                 raised_in: "#{space}::Report#legacy")
      end

      def passed_through(&failing) = origin(&failing)[:passed_through]

      def returned(*names) = names.map { |name| "#{space}::Account##{name} returned nil" }

      it "takes the call on the raising line over a newer one the method made from a line above" do
        expect(passed_through { report.measured(account) }).to eq returned("display", "nickname")
      end

      it "takes the last call that returned nil when none was made on the raising line" do
        expect(passed_through { report.stale(account) }).to eq returned("nickname")
      end

      it "takes the last of two calls on the raising line that returned nil" do
        expect(passed_through { report.fallback(account) }).to eq returned("display", "nickname")
      end

      it "passes over a call the method made from a line below the one that raised" do
        expect(passed_through { report.rounds(account) }).to eq returned("display", "nickname")
      end

      it "follows a call that returned nil into the last call it made that returned nil" do
        expect(passed_through { report.chosen(account) }).to eq returned("chosen", "handle")
      end

      it "looks for the nil a call was handed among the calls made before it, and not after" do
        expect(passed_through { report.noted(account) })
          .to eq ["#{space}::Formatter#shout received nil as argument 1", *returned("nickname")]
      end

      it "passes over a call on the raising line that returned something" do
        found = origin { report.labelled(account) }

        expect(found).to include(returned_by: "#{space}::Account#nickname", raised_in: "#{space}::Report#labelled")
      end

      it "stops at the first call of the request when that was handed the nil from outside" do
        found = origin("GET /shout") { fx[:Formatter].new.shout(nil) }

        expect(found[:sentence]).to eq "`upcase` was called on nil in #{space}::Formatter#shout, during GET /shout; " \
                                       "the nil did not come from a recorded call"
        expect(found[:passed_through]).to eq ["#{space}::Formatter#shout received nil as argument 1"]
        expect(found).not_to include(:kind)
      end

      it "says which of a call's arguments was nil" do
        found = origin { fx[:Formatter].new.pair("a", nil) }

        expect(found[:passed_through]).to eq ["#{space}::Formatter#pair received nil as argument 2"]
      end

      it "names the instance variable the raising line read the nil from" do
        found = origin("GET /footer") { report.footer }

        expect(found[:sentence]).to eq "`strip` was called on nil held in @footer, in #{space}::Report#footer, " \
                                       "during GET /footer"
        expect(found).to include(held_in: "@footer")
        expect(found).not_to include(:returned_by, :passed_through)
      end

      it "says so when the nil came from no recorded call and no instance variable" do
        found = origin("GET /missing") { report.unset }

        expect(found[:sentence]).to eq "`strip` was called on nil in #{space}::Report#unset, during GET /missing; " \
                                       "the nil did not come from a recorded call"
        expect(found).not_to include(:returned_by, :passed_through, :held_in)
        expect(found[:index]).to eq "none: no index was loaded"
      end

      it "answers for the error it is asked about when the request rescued another before it" do
        found = origin { report.twice(account) }

        expect(found).to include(raised_in: "#{space}::Formatter#shout", raised_at: "app/models/formatter.rb:4")
      end

      it "answers for the nil error it is asked about when its line raised others after it" do
        found = Trace.request("GET /either") do
          first = failure { report.either(account, nil) }
          failure { report.either(account, account) }
          account.instance_variable_set(:@nickname, 5)
          failure { report.either(account, nil) }
          Trace.nil_origin(first, root: @dir)
        end

        expect(found[:passed_through]).to eq returned("nickname")
      end

      def failure
        yield
      rescue NoMethodError => e
        e
      end

      it "names the call that raised first when the error unwound others after one that raised another" do
        expect(origin { report.both(account) }).to include(raised_in: "#{space}::Report#title")
      end

      it "names the call that raised when it had rescued another error on the way" do
        expect(origin { report.guarded(account) })
          .to include(raised_in: "#{space}::Report#guarded", returned_by: "#{space}::Account#nickname")
      end

      it "finds the nil error behind an exception that wraps it" do
        found = origin { report.wrapped(account) }

        expect(found).to include(called: "upcase", returned_by: "#{space}::Account#nickname")
      end

      def buried(layers, &failing)
        return failing.call if layers.zero?

        begin
          buried(layers - 1, &failing)
        rescue StandardError
          raise ArgumentError, "layer #{layers}"
        end
      end

      it "looks for the nil error behind seven exceptions that wrap it, and no further" do
        expect(origin { buried(7) { report.title(account) } }).to include(called: "upcase")
        expect(origin { buried(8) { report.title(account) } }).to be_nil
      end

      it "gives the name and the request for a nil error that was made and never raised" do
        made = NoMethodError.new("made by hand", :upcase, receiver: nil)
        found = Trace.request("GET /made") do
          account.label
          Trace.nil_origin(made, root: @dir)
        end

        expect(found.keys).to contain_exactly(:called, :request, :segment)
        expect(found).to include(called: "upcase", request: "GET /made")
      end

      it "says nothing in a request whose thread has recorded no call" do
        found = Thread.new do
          Trace.request("GET /idle") do
            nil.upcase
          rescue NoMethodError => e
            Trace.nil_origin(e, root: @dir)
          end
        end.value

        expect(found).to be_nil
      end

      it "leaves out the request when the trees are not named" do
        found = origin(nil) { report.title(account) }

        expect(found[:sentence]).to end_with "in #{space}::Report#title"
        expect(found).not_to include(:request)
      end

      it "has nothing to say of an error that is not a call on nil" do
        expect(origin { report.missing }).to be_nil
        expect(origin { raise KeyError, "no" }).to be_nil
      end

      it "gives the facts it has when the nil error was raised outside any recorded call" do
        found = origin { report.healthy(account).then { nil.upcase } }

        expect(found.keys).to contain_exactly(:called, :raised_at, :request, :segment)
        expect(found).to include(called: "upcase", raised_at: "#{__FILE__.delete_prefix("#{@dir}/")}:#{__LINE__ - 3}")
      end

      it "says nothing between requests on a thread that has recorded one" do
        Trace.request("GET /fine") { report.healthy(account) }
        error = begin
          nil.upcase
        rescue NoMethodError => e
          e
        end

        expect(Trace.nil_origin(error, root: @dir)).to be_nil
      end

      it "says nothing between requests, or when no request is being recorded" do
        error = begin
          nil.upcase
        rescue NoMethodError => e
          e
        end
        expect(Trace.nil_origin(error, root: @dir)).to be_nil

        Trace.stop
        expect(Trace.nil_origin(error, root: @dir)).to be_nil
      end

      context "when the request is larger than what is read of it" do
        before { allow(NilOrigin).to receive(:most).and_return(120) }

        it "reads the newest rows and says how many it left out" do
          found = origin("GET /title") do
            20.times { report.healthy(account) }
            report.title(account)
          end

          expect(found[:rows_left_out]).to be_positive
          expect(found[:sentence]).to start_with "`upcase` was called on nil"
          expect(found[:request]).to eq "GET /title"
        end

        it "reads a tree that lost the rows of its first calls from the oldest it kept" do
          found = origin("GET /long") { report.long(account) }

          expect(found[:rows_left_out]).to be_positive
          expect(found).to include(raised_in: "#{space}::Report#title", returned_by: "#{space}::Account#nickname")
        end
      end

      context "when the nil passed through more calls than are followed" do
        before { allow(NilOrigin).to receive(:hops).and_return(2) }

        it "stops at the last call it followed down, or up" do
          expect(passed_through { report.shown(account) }).to eq returned("shown", "display")
          expect(passed_through { report.relayed(account) })
            .to eq ["#{space}::Formatter#shout received nil as argument 1",
                    "#{space}::Formatter.loud received nil as argument 1"]
        end
      end
    end

    RSpec.describe NilOrigin,
                   mutant_expression: %w[RuntimeAnalysis::Trace::NilOrigin* RuntimeAnalysis::Trace::Recorder*
                                         RuntimeAnalysis::Trace::Hold::Requests*] do
      describe "what it answers for the rest of the tracer" do
        after { described_class.index = nil }

        def missed
          @raised_on = __LINE__ + 1
          nil.upcase
        rescue NoMethodError => e
          e
        end

        def logger_holding(held)
          Struct.new(:request, :asked) do
            def held(most)
              self.asked = most
              request
            end
          end.new(held)
        end

        it "loads the index a configuration names" do
          configuration = Configuration.new
          configuration.nil_index = "config/shop_nils.json"
          described_class.configure(configuration)

          expect(described_class.index.status).to include("shop_nils.json")
        end

        it "reads as many words of a held request as two megabytes hold, and follows a nil through 32 calls" do
          expect([described_class.most, described_class.hops]).to eq [262_144, 32]
        end

        it "says nothing of an exception that is not a method called on nil" do
          logger = logger_holding(nil)

          expect(described_class.facts(RuntimeError.new("boom"), logger, double("paths"), root: "/app")).to be_nil
          expect(logger.asked).to be_nil
        end

        it "says nothing when no request is held, having asked for the most it reads" do
          logger = logger_holding(nil)
          allow(described_class).to receive(:most).and_return(120)

          expect(described_class.facts(missed, logger, double("paths"), root: "/app")).to be_nil
          expect(logger.asked).to eq 120
        end

        it "says what was called on nil and where, from the rows of the held request" do
          held = { rows: [], ids: {}, segment: "held", left_out: 0 }

          expect(described_class.facts(missed, logger_holding(held), double("paths"), root: File.dirname(__FILE__)))
            .to eq(called: "upcase", raised_at: "nil_origin_spec.rb:#{@raised_on}", segment: "held")
        end
      end

      context "with the C wrapper", :extension do
        let(:mechanism) { :native }

        include_examples "finding where a nil came from"
      end

      context "with a wrapper written in Ruby", :extension do
        let(:mechanism) { :ruby }

        include_examples "finding where a nil came from"
      end
    end
  end
end
