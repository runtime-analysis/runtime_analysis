# frozen_string_literal: true

# no-unit-test: asserted through installer_spec.rb, which pauses discovery and resumes it.

module RuntimeAnalysis
  module Trace
    class Installer
      module Deferral
        BACKLOG_EMPTY = ThreadError

        def pause
          @paused = true
        end

        def resume
          @paused = false
          flush
        end

        def flush
          loop { wrap_deferred(*@pending.deq(true)) }
        rescue BACKLOG_EMPTY
          nil
        end

        private

        def init_deferral
          @pending = Queue.new
        end

        def enqueue(target, name, class_method)
          @pending << [target, name, class_method]
        end

        def wrap_deferred(target, name, class_method)
          Failsafe.attempt { discover(target, name, class_method) }
        end
      end
    end
  end
end
