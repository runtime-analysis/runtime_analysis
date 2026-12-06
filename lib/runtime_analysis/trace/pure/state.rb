# frozen_string_literal: true

# no-unit-test: asserted through state_spec.rb, which runs the call-tree examples against it.

module RuntimeAnalysis
  module Trace
    module Pure
      class State
        HASH_MASK = (1 << 62) - 1
        FOLD_MASK = (1 << 40) - 1
        MULTIPLIER = 1_000_003

        SEQUENCE = Object.new.tap do |seq|
          seq.instance_variable_set(:@mutex, Mutex.new)
          seq.instance_variable_set(:@value, 0)
          def seq.next = @mutex.synchronize { @value += 1 }
        end
        private_constant :SEQUENCE

        def self.next_uuid
          SEQUENCE.next
        end

        attr_reader :path_hash, :gem_run

        attr_accessor :entry_point, :inner_entry

        def tree = @uuid

        def initialize
          @stamped = @capturing = false
          @step = @path_hash = @gem_run = 0
          @hashes = []
          @gem_runs = []
        end

        def enter(frame, gem: false)
          @uuid ||= self.class.next_uuid
          @step += 1
          push(frame.instance_of?(Integer) ? frame : frame.hash, gem)
          [@uuid, @step]
        end

        def within?(depth)
          !@hashes.empty? && @gem_run < depth
        end

        def capturing? = @capturing

        def capture
          @capturing = true
          yield
        ensure
          @capturing = false
        end

        def parent_hash
          @hashes.last
        end

        def idle? = @hashes.empty?

        def depth = @hashes.size

        def first_record?
          return false if @stamped

          @stamped = true
        end

        def leave
          @path_hash = @hashes.pop
          @gem_run = @gem_runs.pop
          roll if @hashes.empty?
        end

        private

        def push(key, gem)
          @hashes.push(@path_hash)
          @path_hash = (((@path_hash & FOLD_MASK) * MULTIPLIER) ^ key) & HASH_MASK
          @gem_runs.push(@gem_run)
          @gem_run = gem ? @gem_run + 1 : 0
        end

        def roll
          @uuid = nil
          @stamped = false
          @step = @path_hash = @gem_run = 0
        end
      end
    end
  end
end
