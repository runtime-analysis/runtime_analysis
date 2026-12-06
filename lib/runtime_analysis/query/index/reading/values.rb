# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        class Values
          UNPRINTED = [false, 0].freeze
          PRINTED_ARGS = 16
          ROLES = { 0 => :received, 1 => :argument, 2 => :keyword, 3 => :returned }.freeze

          attr_reader :receiver, :args, :kwargs, :return

          def initialize
            @receiver = UNPRINTED
            @args = []
            @kwargs = []
          end

          def set(role, key, print)
            setter = ROLES[role]
            __send__(setter, key, print) if setter
          end

          private

          def received(_key, print)
            @receiver = print
          end

          def keyword(name, print)
            kwargs << [name, print]
          end

          def returned(_key, print)
            @return = print
          end

          def argument(position, print)
            return unless (0...PRINTED_ARGS).cover?(position)

            args[position] = print
            args.map! { |each| each || UNPRINTED }
          end
        end
      end
    end
  end
end
