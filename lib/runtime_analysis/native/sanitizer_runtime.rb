# frozen_string_literal: true

require "shellwords"
require "timeout"
require "tmpdir"
require "runtime_analysis/errors"
require "runtime_analysis/platform"

module RuntimeAnalysis
  module Native
    module SanitizerRuntime
      SOURCE = "int main(void) { return 0; }\n"

      module_function

      def probe(flags, cc:, seconds:)
        Dir.mktmpdir { |dir| started(build(dir, cc, flags), seconds) }
      end

      def started(binary, seconds)
        return :unbuilt unless binary

        finishes?(binary, seconds) ? :starts : :hangs
      end

      def build(dir, compiler, flags)
        source = File.join(dir, "probe.c")
        binary = File.join(dir, "probe")
        File.write(source, SOURCE)
        command = [*compiler.shellsplit, *flags.shellsplit, "-o", binary, source]
        binary if system(*command, out: Platform.discard, err: Platform.discard)
      end

      def finishes?(program, seconds)
        pid = spawn(kept_from_shell(program), out: Platform.discard, err: Platform.discard)
        Timeout.timeout(seconds) { Process.waitpid(pid) }
      rescue Errors.timed_out
        abandon(pid)
      end

      def kept_from_shell(program) = [program, program]

      def abandon(pid)
        Process.kill("KILL", pid)
        Process.waitpid(pid)
        false
      end
    end
  end
end
