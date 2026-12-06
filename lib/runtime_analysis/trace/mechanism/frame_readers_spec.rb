# frozen_string_literal: true

require "runtime_analysis/trace/mechanism/frame_readers"
require "tmpdir"

module RuntimeAnalysis
  module Trace
    module Mechanism
      RSpec.describe FrameReaders do
        subject(:readers) { described_class.new }

        around do |example|
          Dir.mktmpdir do |dir|
            @file = File.join(dir, "loader.rb")
            File.write(@file, <<~RUBY)
              class Loader
                def self.for_gem
                  called_from = caller_locations(1, 1).first.path
                  new(called_from)
                end

                def self.quiet = new(nil)

                define_method(:nag) do |text|
                  warn(text, uplevel: 1)
                end

                def initialize(root) = @root = root

                attr_reader :root
              end

              NAG = ->(text) { warn(text, uplevel: 1) }
              Loader.define_method(:where) { caller.first }
              Loader.define_method(:above) { binding.of_caller(1) }

              Loader.class_eval do
                caller_locations(1, 1); define_method(:late) do |text|
                  text
                end end
            RUBY
            example.run
          end
        end

        it "finds a method that reads its caller's frame" do
          expect(readers.reads_caller?(@file, 2)).to be true
        end

        it "leaves a method that does not alone, in a file that has one that does" do
          expect(readers.reads_caller?(@file, 7)).to be false
          expect(readers.reads_caller?(@file, 13)).to be false
        end

        it "finds a method made by define_method whose block warns with uplevel" do
          expect(readers.reads_caller?(@file, 9)).to be true
        end

        it "finds a lambda that does, and a method that asks for its caller by each of the other names" do
          expect([18, 19, 20].map { |line| readers.reads_caller?(@file, line) }).to all(be true)
        end

        it "goes by the method around the line, wherever in the method the line is" do
          expect([3, 4, 5].map { |line| readers.reads_caller?(@file, line) }).to all(be true)
          expect(readers.reads_caller?(@file, 6)).to be false
        end

        it "goes by the innermost of two blocks that end on the same line" do
          expect(readers.reads_caller?(@file, 22)).to be true
          expect(readers.reads_caller?(@file, 23)).to be false
        end

        it "takes a method with no body in the file, a reader made by attr_reader, not to" do
          expect(readers.reads_caller?(@file, 15)).to be false
        end

        it "takes a method whose source it cannot read not to" do
          expect(readers.reads_caller?("(eval at somewhere)", 1)).to be false
          expect(readers.reads_caller?(nil, nil)).to be false
        end

        it "takes a method it has only the file or only the line of not to" do
          expect(readers.reads_caller?(@file, nil)).to be false
          expect(readers.reads_caller?(nil, 2)).to be false
        end

        it "takes every method of a file that mentions a caller reader while there is no parser to read it" do
          allow(RubyParsing).to receive(:available?).and_return(false)

          expect([2, 7, 13].map { |line| readers.reads_caller?(@file, line) }).to all(be true)
        end

        it "takes a method of a file that mentions no reader not to, with no parser either" do
          allow(RubyParsing).to receive(:available?).and_return(false)
          File.write(@file, "class Loader\n  def self.quiet = new(nil)\nend\n")

          expect(readers.reads_caller?(@file, 2)).to be false
        end

        it "parses each file once" do
          allow(RubyParsing).to receive(:tree_of_file).and_call_original
          [2, 7, 9].each { |line| readers.reads_caller?(@file, line) }

          expect(RubyParsing).to have_received(:tree_of_file).with(@file).once
        end

        it "reads each file once" do
          allow(File).to receive(:read).and_call_original
          3.times { readers.reads_caller?(@file, 2) }

          expect(File).to have_received(:read).with(@file).once
        end
      end
    end
  end
end
