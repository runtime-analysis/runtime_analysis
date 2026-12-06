# frozen_string_literal: true

require "runtime_analysis"
require "runtime_analysis/host/minitest_integration"

module RuntimeAnalysis
  module Host
    RSpec.describe MinitestIntegration do
      let(:runner) do
        Class.new do
          attr_reader :name

          def initialize(name)
            @name = name
          end

          def run
            { ran_under: RuntimeAnalysis.entry_point }
          end
        end
      end

      let(:test_case) do
        integration = described_class
        Class.new(runner) do
          prepend integration

          define_method(:test_reads_a_book) { nil }
        end
      end

      let(:test_line) { test_case.instance_method(:test_reads_a_book).source_location.last }

      it "stamps the test's file and line as the entry point while it runs" do
        seen = test_case.new(:test_reads_a_book).run

        expect(seen).to eq(ran_under: "./#{__FILE__.delete_prefix("#{Platform.gem_root}/")}:#{test_line}")
      end

      it "stamps a test run as `ruby test/reads_test.rb`, where Ruby gives the file as it was typed" do
        test = test_case.new(:test_reads_a_book)
        allow(test).to receive(:method).with(:test_reads_a_book)
                                       .and_return(instance_double(Method, source_location: ["test/reads_test.rb", 7]))

        expect(test.run).to eq(ran_under: "./test/reads_test.rb:7")
      end

      it "clears the entry point once the test has run" do
        test_case.new(:test_reads_a_book).run

        expect(RuntimeAnalysis.entry_point).to be_nil
      end

      it "is followed by every Minitest test, once asked to" do
        tests = stub_const("Minitest::Test", Class.new)
        described_class.follow

        expect(tests.ancestors.first).to be described_class
      end
    end
  end
end
