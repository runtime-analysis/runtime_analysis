# frozen_string_literal: true

require "runtime_analysis/platform"

module RuntimeAnalysis
  module Recording
    class Seen
      ENTRY_POINTS_A_LONG_LIVED_SERVER_MAY_KEEP = 10_000
      SECONDS_BETWEEN_REPORTS = 60

      def self.nothing = Nothing.new

      def initialize(limit: ENTRY_POINTS_A_LONG_LIVED_SERVER_MAY_KEEP, every: SECONDS_BETWEEN_REPORTS,
                     lock: Mutex.new, clock: Platform.public_method(:monotonic_seconds), &report)
        @limit = limit
        @lock = lock
        @report = report
        wait(every, clock)
        count_for(Process.pid)
      end

      def tree(entry_point)
        @report&.call(self) if @lock.synchronize { due_after(entry_point) }
      end

      def to_h
        @lock.synchronize { @tally.to_h }
      end

      private

      def wait(every, clock)
        @every = every
        @clock = clock
        @due = clock.call + every
      end

      def count_for(pid)
        @pid = pid
        @tally = Tally.new(@limit)
      end

      def due_after(entry_point)
        forked = forked?
        @tally.tree(entry_point)
        forked || due?
      end

      def forked?
        pid = Process.pid
        !pid.equal?(@pid) && count_for(pid)
      end

      def due?
        now = @clock.call
        now >= @due && (@due = now + @every)
      end
    end
  end
end

require_relative "seen/tally"
require_relative "seen/nothing"
