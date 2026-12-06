# frozen_string_literal: true

require "runtime_analysis/trace/recorder/raise_site"

module RuntimeAnalysis
  module Trace
    class Recorder
      RSpec.describe RaiseSite do
        def raised
          yield
        rescue StandardError => e
          e
        end

        it "says where an exception was raised" do
          error = raised { nil.upcase }
          expect(described_class.of(error)).to eq [__FILE__, __LINE__ - 1]
        end

        it "says which method was missing and the class of what it was called on" do
          expect(described_class.missing(raised { nil.upcase })).to eq %w[upcase NilClass]
          expect(described_class.missing(raised { "text".unlock! })).to eq %w[unlock! String]
        end

        it "has nothing to say about a missing method for any other exception" do
          expect(described_class.missing(raised { raise ArgumentError, "bad" })).to be_nil
        end

        it "copes with a name error that has no receiver" do
          expect(described_class.missing(raised { raise NameError.new("gone", :gone) })).to eq ["gone", nil]
        end

        it "copes with an exception that was never raised, so has no backtrace" do
          expect(described_class.of(RuntimeError.new("unraised"))).to be_nil
        end

        it "does not ask the exception itself, which may override these" do
          custom = Class.new(NoMethodError) do
            def backtrace_locations = raise("asked the exception")
            def name = raise("asked the exception")
          end
          error = raised { raise custom.new("x", :thing, receiver: nil) }

          expect(described_class.of(error).first).to eq __FILE__
          expect(described_class.missing(error)).to eq %w[thing NilClass]
        end
      end
    end
  end
end
