# frozen_string_literal: true

require "tmpdir"
require "runtime_analysis/trace/installer/wrapping/ivar_writes"

module RuntimeAnalysis
  module Trace
    class Installer
      module Wrapping
        RSpec.describe IvarWrites do
          around do |example|
            Dir.mktmpdir do |dir|
              @path = File.join(dir, "refunds.rb")
              example.run
            end
          end

          subject(:writes) { described_class.new }

          def written_by(source, line)
            File.write(@path, source)
            described_class.new.of(@path, line)
          end

          it "names every ivar a method assigns, once each, in the order written" do
            source = <<~RUBY
              class Refund
                def withhold(reason)
                  @refund = nil
                  @reason = reason
                  @refund = 0 if reason.empty?
                end
              end
            RUBY

            expect(written_by(source, 2)).to eq %i[@refund @reason]
          end

          it "counts ||=, &&=, += and a multiple assignment as writes" do
            source = <<~RUBY
              def settle
                @total ||= 0
                @open &&= false
                @count += 1
                @first, @last = pair
              end
            RUBY

            expect(written_by(source, 1)).to eq %i[@total @open @count @first @last]
          end

          it "counts a write nested inside another write" do
            source = "def pair\n  @left = @right = 0\n  @total ||= @count = 1\n  nil\nend\n"

            expect(written_by(source, 1)).to eq %i[@left @right @total @count]
          end

          it "leaves out what a def nested inside writes, which runs on its own call" do
            source = <<~RUBY
              def outer
                @mine = 1
                define_singleton_method(:x) { @block = 2 }
                def inner = @theirs = 3
              end
            RUBY

            expect(written_by(source, 1)).to eq %i[@mine @block]
          end

          it "leaves out an ivar written only by the method's last expression, whose value the call returns" do
            memoised = "def user = @user ||= find_user\n"
            setter = "def name=(value)\n  @name = value\nend\n"
            counter = "def bump\n  log\n  @count += 1\nend\n"
            pair = "def reset\n  @kept = nil\n  @gone = 0\nend\n"

            expect([written_by(memoised, 1), written_by(setter, 1), written_by(counter, 1), written_by(pair, 1)])
              .to eq [[], [], [], %i[@kept]]
          end

          it "keeps an ivar the last expression writes when the method writes it elsewhere too, or writes others" do
            source = <<~SOURCE
              def total
                @total = 0 if stale?
                @seen = true
                @total ||= sum
              end
            SOURCE

            expect(written_by(source, 1)).to eq %i[@total @seen]
          end

          it "keeps an ivar the last expression writes inside a rescue, which may not be what the call returns" do
            source = "def load\n  @data = fetch\nrescue IOError\n  nil\nend\n"

            expect(written_by(source, 1)).to eq %i[@data]
          end

          it "finds nothing for a method that only reads ivars" do
            expect(written_by("def total = @total + @tax\n", 1)).to eq []
          end

          it "finds nothing at a line where no method starts, or in a file it cannot read" do
            expect(written_by("@top = 1\n", 1)).to eq []
            expect(writes.of(File.join(File.dirname(@path), "missing.rb"), 1)).to eq []
            expect(writes.of(nil, 1)).to eq []
          end

          it "finds nothing without Prism, and reads no file" do
            allow(RubyParsing).to receive_messages(available?: false, tree_of_file: nil)

            expect(written_by("def a = (@a = 1; nil)\n", 1)).to eq []
            expect(RubyParsing).not_to have_received(:tree_of_file)
          end

          it "finds nothing in a file the parser fails on" do
            allow(RubyParsing).to receive(:tree_of_file).and_raise(ArgumentError)
            allow(Failsafe).to receive(:report)
            Failsafe.strict = false

            expect(written_by("def a = (@a = 1; nil)\n", 1)).to eq []
          ensure
            Failsafe.strict = true
            Failsafe.reset
          end

          it "reads a file once however many of its methods are asked about" do
            source = "def a = (@a = 1; nil)\ndef b = (@b = 2; nil)\n"
            File.write(@path, source)
            allow(RubyParsing).to receive(:tree_of_file).and_call_original

            expect([writes.of(@path, 1), writes.of(@path, 2)]).to eq [%i[@a], %i[@b]]
            expect(RubyParsing).to have_received(:tree_of_file).once
          end
        end
      end
    end
  end
end
