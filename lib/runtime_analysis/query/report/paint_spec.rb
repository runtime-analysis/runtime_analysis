# frozen_string_literal: true

require "stringio"
require "runtime_analysis/query/report/paint"

module RuntimeAnalysis
  module Query
    module Report
      RSpec.describe Paint do
        let(:terminal) { Class.new(StringIO) { def tty? = true }.new }

        it "wraps text in the codes for its styles, and resets after it" do
          expect(described_class.new(true).call("ok", :bold, :green)).to eq "\e[1;32mok\e[0m"
        end

        it "hands text back as it came when it is off, or given no style" do
          expect(described_class.new(false).call("ok", :red)).to eq "ok"
          expect(described_class.new(true).call("ok")).to eq "ok"
        end

        it "refuses a style it does not know" do
          expect { described_class.new(true).call("ok", :blink) }.to raise_error(KeyError)
        end

        describe ".for" do
          it "paints for a terminal" do
            expect(described_class.for(terminal, {}).call("ok", :red)).to eq "\e[31mok\e[0m"
          end

          it "does not paint for a pipe or a file" do
            expect(described_class.for(StringIO.new, {}).call("ok", :red)).to eq "ok"
          end

          it "does not paint when NO_COLOR is set, whatever it is set to" do
            expect(described_class.for(terminal, { "NO_COLOR" => "" }).call("ok", :red)).to eq "ok"
          end

          it "reads NO_COLOR from the environment when it is given none" do
            stub_const("ENV", { "NO_COLOR" => "1" })

            expect(described_class.for(terminal).call("ok", :red)).to eq "ok"
          end
        end

        it "shows text that is already painted as it is when on, and without its codes when off" do
          painted = described_class.new(true).call("ok", :red)

          expect(described_class.new(true).show(painted)).to eq painted
          expect(described_class.new(false).show(painted)).to eq "ok"
        end

        it "takes its codes back out of text" do
          painted = described_class.new(true).call("ok", :bold, :cyan)

          expect(described_class.strip("a #{painted} b")).to eq "a ok b"
        end
      end
    end
  end
end
