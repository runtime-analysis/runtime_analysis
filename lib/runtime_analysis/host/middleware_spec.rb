# frozen_string_literal: true

require "runtime_analysis"
require "runtime_analysis/query"
require "tmpdir"
require "securerandom"

module RuntimeAnalysis
  module Host
    RSpec.describe Middleware do
      def env(path, verb = "GET") = { "REQUEST_METHOD" => verb, "PATH_INFO" => path }

      describe "#call" do
        let(:seen) { [] }
        let(:app) do
          lambda do |env|
            seen << RuntimeAnalysis.entry_point
            [200, {}, [env["PATH_INFO"]]]
          end
        end

        it "hands the request on and the response back" do
          expect(described_class.new(app).call(env("/books"))).to eq [200, {}, ["/books"]]
        end

        it "names the request as the entry point of the call trees it produces" do
          described_class.new(app).call(env("/books", "POST"))

          expect(seen).to eq ["POST /books"]
          expect(RuntimeAnalysis.entry_point).to be_nil
        end

        it "leaves the naming to the framework when told to" do
          described_class.new(app, entry_point: false).call(env("/books"))

          expect(seen).to eq [nil]
        end

        context "when the recorder fails around the request" do
          around do |example|
            Failsafe.reset
            Failsafe.strict = false
            example.run
          ensure
            Failsafe.strict = true
            Failsafe.reset
          end

          let(:unreadable) do
            Hash.new { raise KeyError, "no such key" }.merge("PATH_INFO" => "/books")
          end
          let(:failing) { ->(_env) { raise mine } }
          let(:mine) { RuntimeError.new("the app's own") }

          it "serves the response when the request cannot be named" do
            response = nil
            expect { response = described_class.new(app).call(unreadable) }.to output(/inside the recorder/).to_stderr

            expect(response).to eq [200, {}, ["/books"]]
            expect(seen).to eq [nil]
            expect(Failsafe.errors).to eq 1
          end

          it "raises the app's own exception, the same object, when the request cannot be named" do
            expect { expect { described_class.new(failing).call(unreadable) }.to raise_error(mine) }.to output.to_stderr
          end
        end

        it "is the request errors-only recording keeps or discards" do
          allow(RuntimeAnalysis).to receive(:request).and_call_original
          described_class.new(app).call(env("/books"))

          expect(RuntimeAnalysis).to have_received(:request).with("GET /books")
        end
      end

      describe "errors-only recording, end to end" do
        around do |example|
          Dir.mktmpdir do |dir|
            @dir = File.realpath(dir)
            example.run
          end
        end

        let(:recording) { File.join(@dir, "rec") }
        let(:name) { "RaShop#{SecureRandom.hex(4)}" }
        let(:shop) do
          File.write(File.join(@dir, "ra_shop.rb"), <<~RUBY)
            class #{name}
              def self.call(env)
                env["PATH_INFO"] == "/title" ? [200, {}, [new.title]] : [200, {}, [new.greeting]]
              end

              def title = nickname.upcase
              def nickname = @nickname
              def greeting = "hello"
            end
          RUBY
          load File.join(@dir, "ra_shop.rb")
          described_class.new(Object.const_get(name))
        end

        before do
          %i[@configuration @logger].each { |name| RuntimeAnalysis.instance_variable_set(name, nil) }
          RuntimeAnalysis.instance_variable_set(:@running, false)
          RuntimeAnalysis.configure do |c|
            c.included = [@dir]
            c.recording_dir = recording
            c.errors_only = true
          end
          RuntimeAnalysis.start!
        end

        after do
          RuntimeAnalysis.finish!
          RuntimeAnalysis.instance_variable_set(:@configuration, nil)
        end

        def segments
          RuntimeAnalysis.finish!
          Query.segments(recording)
        end

        def rows(segment) = File.readlines(segment).map { |line| JSON.parse(line) }

        it "leaves no segment on disk for a healthy request" do
          expect(shop.call(env("/greeting"))).to eq [200, {}, ["hello"]]

          expect(segments).to be_empty
        end

        it "writes exactly one segment for a failing request, holding that request's rows and no other's" do
          shop.call(env("/greeting"))
          expect { shop.call(env("/title")) }.to raise_error(NoMethodError)
          shop.call(env("/greeting"))

          expect(segments.length).to eq 1
          expect(rows(segments.first).first(2)).to match [Recording.format_header,
                                                          [op(:held), 0, an_instance_of(Integer)]]

          tree, = trees = Query.load(recording).trees
          expect(trees.length).to eq 1
          expect(tree.entry_point).to eq "GET /title"
          expect(tree.nodes.map { |node| node.callee.identity })
            .to eq ["#{name}.call", "#{name}#title", "#{name}#nickname"]
        end

        it "holds what says where the nil came from: the method that returned it and the call that raised on it" do
          expect { shop.call(env("/title")) }.to raise_error(NoMethodError)
          segments

          _call, title, nickname = Query.load(recording).trees.first.nodes
          expect(nickname.return.klass).to eq "NilClass"
          expect(title.unwind).to have_attributes(klass: "NoMethodError", missing: "upcase", receiver: "NilClass",
                                                  file: File.join(@dir, "ra_shop.rb"), line: 6)
        end

        it "counts the requests it wrote" do
          2.times { expect { shop.call(env("/title")) }.to raise_error(NoMethodError) }
          shop.call(env("/greeting"))

          expect(RuntimeAnalysis.stats).to include(kept: 2)
          expect(segments.length).to eq 2
        end

        it "says how large the largest request was, for the ring to be sized against" do
          shop.call(env("/greeting"))
          healthy = RuntimeAnalysis.stats[:largest_request]
          expect { shop.call(env("/title")) }.to raise_error(NoMethodError)

          expect(healthy).to be_between(100, 1_000)
          expect(RuntimeAnalysis.stats[:largest_request]).to be > healthy
        end

        context "with a ring of the smallest size" do
          before do
            RuntimeAnalysis.finish!
            RuntimeAnalysis.configuration.ring = "64KB"
            RuntimeAnalysis.start!
          end

          it "records as before" do
            expect { shop.call(env("/title")) }.to raise_error(NoMethodError)

            expect(segments.length).to eq 1
          end
        end
      end
    end

    RSpec.describe "Host.middleware", mutant_expression: "RuntimeAnalysis::Host.middleware" do
      it "is the Rack middleware the root names RuntimeAnalysis::Middleware" do
        expect(Host.middleware).to be Middleware
      end
    end
  end
end
