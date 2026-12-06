# frozen_string_literal: true

# no-unit-test: asserted through trace/nil_origin/provenance_spec.rb, case by case.

module RuntimeAnalysis
  module Trace
    class NilOrigin
      class Weighed
        Set = Struct.new(:made, :frame, :assigned, :given)

        class Set
          def name = frame.fetch(1)
          def writer? = name.end_with?("=")
          def builder? = name == :initialize
        end

        def self.set?(found) = found.instance_of?(Set)

        def initialize(made, frame, assigned)
          @made = made
          @frame = frame
          @assigned = assigned
          @given = shown
        end

        def set
          Set.new(@made, @frame, sole, @given) if @given
        end

        def candidates
          @assigned.map { |found| Set.new(@made, @frame, found) }
        end

        def unsure
          @given.nil? ? candidates : []
        end

        def last?
          !@made.raised && @assigned.any?(&:always)
        end

        private

        def sole
          @assigned.first if @assigned.size == 1
        end

        def shown
          param = sole&.param or return nil
          param.keyword ? keyword(param) : positional(param)
        end

        def positional(param)
          return value(@made.nil_args.include?(param.index)) if param.index < @made.stored

          left_out(param) if param.index >= @made.given
        end

        def keyword(param)
          name = param.name.to_s
          @made.keywords.key?(name) ? value(@made.keywords.fetch(name)) : left_out(param)
        end

        def value(is_nil) = is_nil && :nil

        def left_out(param) = param.default_nil && :default
      end
    end
  end
end
