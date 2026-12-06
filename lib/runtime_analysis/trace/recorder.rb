# frozen_string_literal: true

require_relative "state"
require_relative "recorder/paths"
require_relative "recorder/class_name"
require_relative "recorder/fingerprint"
require_relative "recorder/raise_site"
require_relative "recorder/unwinding"
require_relative "installer/registry"
require_relative "inclusion"
require_relative "recorder/reachability"
require_relative "recorder/frame_key"
require_relative "recorder/row_emission"
require_relative "recorder/tree_steps"
require_relative "recorder/safe_steps"
require_relative "nil_origin"
require "runtime_analysis/failsafe"

module RuntimeAnalysis
  module Trace
    class Recorder
      include RowEmission
      include Reachability
      include TreeSteps
      include SafeSteps

      ENTERED = Object.new.freeze

      BLOCK_FORM_OFFSET = 3
      RUBY_OFFSET = 3
      ENTRY_KEYWORDS_AS_HASH = 5

      attr_reader :novelty, :logger, :hold, :seen

      def self.class_names = ClassName
      def self.raise_site(error) = RaiseSite.of(error)
      def self.missing(error) = RaiseSite.missing(error)
      def self.raised_since(handled) = Unwinding.since(handled)

      def initialize(registry:, inclusion:, logger:, capture:)
        choose_calls_by(registry, inclusion, capture.novelty)
        write_to(logger, capture.tier, capture.hold)
        @seen = capture.seen
      end

      def record(id, receiver, args = nil, kwargs = nil, &block)
        token = before(id, receiver, args, kwargs, BLOCK_FORM_OFFSET)
        token ? traced(token, &block) : block.call
      end

      def capture_head(id, receiver)
        state = State.current
        return nil if state.capturing?

        state.capture { head_for(id, receiver, state) }
      end

      def head_for(id, receiver, state)
        entry = @registry.fetch(id)
        return nil unless reachable?(entry, state)

        head = [frame_for(entry, receiver), *enter(state, id, receiver, entry), gem?(entry),
                entry.fetch(ENTRY_KEYWORDS_AS_HASH), entry.fetch(7)]
        record_call? ? head : ENTERED
      end

      def emit_tail(head, receiver, args, kwargs, loc)
        return leave(State.current) unless direct?(head, loc)

        State.current.capture { tail_for(head, receiver, *received(head, args, kwargs), loc) }
      end

      def tail_for(head, receiver, args, kwargs, loc)
        stamp_entry(head.fetch(1)) if State.current.first_record?
        emit(head, loc, receiver, args, kwargs)
        emit_answered(head, args)
        return emit_values(head, receiver, args, kwargs) if head.fetch(HEAD_PROBED)

        @tier >= 3 ? head[1, 2] : ENTERED
      end

      def stamp_inner_entry
        state = State.current
        tree = state.tree
        state.capture { log_inner_entry(tree) } if tree
      end

      def stats
        counts = { routes: @paths.size }
        counts.merge!(recorded: @novelty.recorded, skipped: @novelty.skipped) if @novelty
        counts.merge!(hold_counts) if @hold
        counts
      end

      def nil_origin(error, root)
        State.current.capture { NilOrigin.facts(error, @logger, @paths, root: root) }
      end

      private

      def choose_calls_by(registry, inclusion, novelty)
        @registry = registry
        @inclusion = inclusion
        @novelty = novelty
      end

      def write_to(logger, tier, hold)
        @logger = logger
        @tier = tier
        @hold = hold
        @paths = Paths.new
      end

      def hold_counts
        { kept: @hold.kept, largest_request: @logger.largest_request, reported_outside_request: @hold.unplaced }
      end

      def complete(token, error, result)
        return unless token.instance_of?(Array)

        State.current.capture { log_outcome(token, error, result) }
      end

      def log_outcome(token, error, result)
        if error
          log_unwind(token, error) if @tier >= 4
        else
          log_returned(token, result)
        end
      end

      def record_call?
        @novelty.nil? || @novelty.record?(State.current.path_hash)
      end

      def path_for(frame, loc)
        state = State.current
        @paths.define(state.path_hash, state.parent_hash, frame, loc)
      end

      def frame_for(entry, receiver)
        name, class_method, file, line = entry
        # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
        [ClassName.of(receiver), name, file, line, class_method || Module === receiver]
        # rubocop:enable Style/CaseEquality
      end
    end
  end
end
