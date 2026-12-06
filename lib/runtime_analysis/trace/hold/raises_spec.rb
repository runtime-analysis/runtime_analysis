# frozen_string_literal: true

require "runtime_analysis/trace"

module RuntimeAnalysis
  module Trace
    class Hold
      RSpec.describe Raises do
        subject(:raises) { described_class.new(request) }

        let(:request) { Struct.new(:kept) { def keep(object, error) = kept << [object, error] }.new([]) }
        let(:raised) { Struct.new(:raised_exception, :binding) }

        def frame_holding(account, note)
          account.invoice_prefix.upcase
        rescue NoMethodError => e
          [e, binding]
        end

        def account = Struct.new(:invoice_prefix).new(nil)

        it "keeps every local of the frame that called a method on nil" do
          held = account
          error, frame = frame_holding(held, "urgent")

          raises.heard(raised.new(error, frame))

          expect(request.kept.map(&:first)).to contain_exactly(held, "urgent", error)
          expect(request.kept.map(&:last).uniq).to eq [error]
        end

        it "keeps nothing for an error that is not a method called on nil" do
          raises.heard(raised.new(ArgumentError.new("bad"), binding))

          expect(request.kept).to be_empty
        end

        it "keeps nothing for a method missing on an object that is not nil" do
          error = begin
            1.unlock!
          rescue NoMethodError => e
            e
          end

          raises.heard(raised.new(error, binding))

          expect(request.kept).to be_empty
        end
      end
    end
  end
end
