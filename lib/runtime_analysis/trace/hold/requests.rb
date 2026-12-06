# frozen_string_literal: true

# no-unit-test: asserted through trace/hold_spec.rb, which records requests through these.

module RuntimeAnalysis
  module Trace
    class Hold
      module Requests
        def request(identity = nil, &)
          return held_request(identity, &) unless Failsafe.attempt { identity && entry_point }

          with_inner_entry(identity) { held_request(&) }
        end

        def keep_request
          Failsafe.attempt { hold&.failed }
        end

        def reported(kept_already)
          Failsafe.attempt { hold&.reported(kept_already) }
        end

        def nil_origin(error, root: Dir.pwd)
          Failsafe.attempt { @recorder.nil_origin(error, root) if hold&.open? }
        end

        private

        def held_request(identity = nil, &)
          named = Failsafe.attempt { name_request(identity) }
          held = Failsafe.attempt { hold }
          held ? held.request(&) : yield
        ensure
          Failsafe.attempt { self.entry_point = nil } if named
        end

        def name_request(identity)
          self.entry_point = identity unless entry_point
        end

        def hold
          @recorder.hold if enabled?
        end
      end
    end
  end
end
