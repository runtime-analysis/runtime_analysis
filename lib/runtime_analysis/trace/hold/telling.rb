# frozen_string_literal: true

require "runtime_analysis/failsafe"

module RuntimeAnalysis
  module Trace
    class Hold
      class Telling
        UNTOLD = "runtime_analysis: error_signal is :tracker, and an exception left a request before anything " \
                 "called RuntimeAnalysis.reported. If your tracker ignored that error, nothing is wrong. If it " \
                 "reported it, no failed request is being kept: " \
                 "https://www.runtimeanalyz.ing/configuration#your-error-tracker"
        OUTSIDE = "runtime_analysis: RuntimeAnalysis.reported was called with no request open, so nothing was " \
                  "kept and no nil could be traced. Either the error was reported outside any request, or a job " \
                  "runner needs RuntimeAnalysis.job around each job, for which Sidekiq has the " \
                  "runtime_analysis-sidekiq gem: " \
                  "https://www.runtimeanalyz.ing/configuration#errors-only-recording. Later ones are counted in " \
                  "RuntimeAnalysis.stats[:reported_outside_request] and not reported."

        attr_reader :unplaced

        def initialize(warns)
          @warns = warns
          @unplaced = 0
        end

        def told
          @told = true
        end

        def untold
          return if @told || @said || !@warns

          @said = true
          Failsafe.report(UNTOLD)
        end

        def outside
          @unplaced += 1
          Failsafe.report(OUTSIDE) if @warns && @unplaced == 1
        end
      end
    end
  end
end
