# frozen_string_literal: true

require "runtime_analysis/native/sanitizer_runtime"

module RuntimeAnalysis
  module Native
    RSpec.describe SanitizerRuntime do
      def compiler_of(program)
        write = %(while [ "$1" != -o ]; do shift; done; printf '#!/bin/sh\\n%s\\n' '#{program}' > "$2"; chmod +x "$2")
        ["sh", "-c", write, "cc"].shelljoin
      end

      def quietly(&)
        expect { expect(&).not_to output.to_stdout_from_any_process }.not_to output.to_stderr_from_any_process
      end

      def in_a_temporary_directory_named(name)
        Dir.mktmpdir do |dir|
          kept = ENV.fetch("TMPDIR", nil)
          ENV["TMPDIR"] = File.join(dir, name).tap { |spaced| Dir.mkdir(spaced) }
          yield
        ensure
          ENV["TMPDIR"] = kept
        end
      end

      let(:compiler) { "#{Platform.c_compiler} -g" }

      it "says an empty program starts, built by a compiler and with flags that are each several words" do
        expect(described_class.probe("-O0 -Wall", cc: compiler, seconds: 5)).to eq :starts
      end

      it "says so when the compiler builds nothing with the flags, and keeps what the compiler printed to itself" do
        quietly { expect(described_class.probe("-Dmain=nowhere", cc: compiler, seconds: 5)).to eq :unbuilt }
        refusing = "sh -c 'echo no; echo no >&2; exit 1' cc"
        quietly { expect(described_class.probe("", cc: refusing, seconds: 5)).to eq :unbuilt }
      end

      it "keeps what the program prints to itself" do
        chatty = compiler_of("echo out; echo err >&2")
        quietly { expect(described_class.probe("", cc: chatty, seconds: 5)).to eq :starts }
      end

      it "says the program hangs when it is still running after the time given, without waiting for it" do
        started = Platform.monotonic_seconds

        in_a_temporary_directory_named("with a space") do
          expect(described_class.probe("", cc: compiler_of("exec sleep 3"), seconds: 0.2)).to eq :hangs
        end
        expect(Platform.monotonic_seconds - started).to be < 2
      end

      it "ends the program that hangs, and takes no other child of this process for it" do
        bystander = spawn("true")

        expect(described_class.probe("", cc: compiler_of("exec sleep 3"), seconds: 0.2)).to eq :hangs
        expect(Process.wait(bystander)).to eq bystander
        expect { Process.wait(-1, Platform.without_waiting) }.to raise_error(Errors.no_child_left)
      end

      it "leaves nothing in the directory it was called from" do
        Dir.mktmpdir do |dir|
          Dir.chdir(dir) { described_class.probe("", cc: compiler_of("exit 0"), seconds: 5) }

          expect(Dir.children(dir)).to eq []
        end
      end
    end
  end
end
