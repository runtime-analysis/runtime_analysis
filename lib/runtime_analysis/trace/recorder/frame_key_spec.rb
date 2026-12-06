# frozen_string_literal: true

require "runtime_analysis/trace/recorder/frame_key"

module RuntimeAnalysis
  module Trace
    class Recorder
      RSpec.describe FrameKey do
        let(:classes) { Array.new(3) { Class.new } }
        let(:machine_integer) { (1 << 62) - 1 }

        def entry(salt = nil) = [:title, false, "app/book.rb", 3, nil, false, salt]

        def keys(ids, salts = [nil])
          ids.to_a.product(salts.to_a, classes).map { |id, salt, klass| described_class.of(id, klass.new, entry(salt)) }
        end

        it "is the same for a method whichever object of a class received the call" do
          klass = classes.first

          expect(described_class.of(7, klass.new, entry)).to eq described_class.of(7, klass.new, entry)
        end

        it "takes a class that received the call itself as the class it is" do
          expect(described_class.of(7, classes.first, entry)).not_to eq described_class.of(7, classes.last, entry)
        end

        it "tells every method from every other, and each class that received it" do
          expect(keys(1..64).uniq.size).to eq 64 * 3
        end

        it "stays a machine integer on every Ruby, however large the method's number" do
          expect(keys([2**40, 2**45])).to all(be_between(0, machine_integer))
        end

        context "in a Ruby without the extension, which folds the key itself", :no_extension do
          it "tells a method defined again from the one before, by the salt its entry carries" do
            expect(keys(1..8, 0...1024).uniq.size).to eq 8 * 1024 * 3
          end

          it "stays a machine integer whatever the salt, which is a hash and may be negative" do
            expect(keys([2**40], [-(2**61), 2**61])).to all(be_between(0, machine_integer))
          end
        end
      end
    end
  end
end
