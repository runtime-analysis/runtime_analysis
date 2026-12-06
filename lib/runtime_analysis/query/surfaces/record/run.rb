# frozen_string_literal: true

require "runtime_analysis/errors"

module RuntimeAnalysis
  module Query
    module Surfaces
      class Record
        module Run
          SIGNALLED = 128

          module_function

          def call(env, line, chdir:)
            wait_through_interrupts(Process.spawn(env, line, chdir: chdir))
          rescue Errors.missing_file => e
            raise ArgumentError, e
          end

          def wait_through_interrupts(pid)
            status = Process.wait2(pid).last
            status.exitstatus || (SIGNALLED + status.termsig)
          rescue Interrupt
            retry
          end
        end
      end
    end
  end
end
