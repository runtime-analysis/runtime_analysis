# frozen_string_literal: true

# no-unit-test: asserted through recorder_spec.rb, which records calls through the recorder.

module RuntimeAnalysis
  module Trace
    class Recorder
      module RowEmission
        private

        def emit((frame, uuid, step), loc, receiver, args, kwargs)
          @logger.log_call(
            stack_uuid: uuid, step: step, path: path_for(frame, loc), call_file: loc&.path, call_line: loc&.lineno,
            arg_classes: arg_classes(args), receiver_id: receiver_id(receiver), arg_ids: arg_ids(args)
          )
          emit_kwargs(uuid, step, kwargs) if capture_kwargs?(kwargs)
        end

        def emit_answered((frame, uuid, step), args)
          name = args&.first if frame.fetch(1) == :method_missing
          # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
          @logger.log_answered(stack_uuid: uuid, step: step, name: name) if Symbol === name
          # rubocop:enable Style/CaseEquality
        end

        def received(head, args, kwargs)
          return [args, kwargs] unless head.fetch(HEAD_KEYWORDS_AS_HASH) && kwargs && !kwargs.empty?

          [[*args, kwargs], nil]
        end

        def stamp_entry(uuid)
          entry_point = State.current.entry_point
          @seen.tree(entry_point)
          @logger.log_entry(stack_uuid: uuid, entry_point: entry_point) if entry_point
          log_inner_entry(uuid)
        end

        def log_inner_entry(uuid)
          identity = State.current.inner_entry
          @logger.log_inner_entry(stack_uuid: uuid, identity: identity) if identity
        end

        def emit_kwargs(uuid, step, kwargs)
          @logger.log_kwargs(
            stack_uuid: uuid, step: step,
            kwarg_classes: kwargs.transform_values { |value| ClassName.of_value(value) },
            kwarg_ids: (kwargs.transform_values { |value| ClassName.id_of(value) } if @tier >= 3)
          )
        end

        def capture_kwargs?(kwargs)
          @tier >= 2 && kwargs && !kwargs.empty?
        end

        def log_return((uuid, step), result)
          @logger.log_return(
            stack_uuid: uuid, step: step, return_class: ClassName.of_value(result), return_id: ClassName.id_of(result),
            elements: element_capture(result)
          )
        end

        MAX_ELEMENTS = 16
        HEAD_KEYWORDS_AS_HASH = 4
        HEAD_PROBED = 5
        RECEIVER = 0
        POSITIONAL = 1
        KEYWORD = 2
        RETURNED = 3

        def emit_values((_, uuid, step), receiver, args, kwargs)
          log_value(uuid, step, RECEIVER, 0, Fingerprint.identity(receiver))
          log_positionals(uuid, step, args) if args
          kwargs&.each { |name, value| log_keyword(uuid, step, name, value) }
          [uuid, step, true]
        end

        def log_positionals(uuid, step, args)
          args.first(MAX_ELEMENTS).each_with_index do |arg, index|
            log_value(uuid, step, POSITIONAL, index, Fingerprint.of(arg))
          end
        end

        def log_keyword(uuid, step, name, value)
          # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
          return unless Symbol === name
          # rubocop:enable Style/CaseEquality

          how, print = Fingerprint.of(value)
          @logger.log_value(stack_uuid: uuid, step: step, role: KEYWORD, key: name, how: how, print: print)
        end

        def log_returned(token, result)
          return log_return(token, result) unless token.fetch(2, false)

          log_return(token, result) if @tier >= 3
          log_value(*token.first(2), RETURNED, 0, Fingerprint.of(result))
        end

        def log_value(uuid, step, role, key, (how, print))
          @logger.log_value(stack_uuid: uuid, step: step, role: role, key: key, how: how, print: print)
        end

        def element_capture(result)
          # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
          return unless Array === result
          # rubocop:enable Style/CaseEquality

          [result.size, result.first(MAX_ELEMENTS).map do |element|
            [ClassName.of_value(element), ClassName.id_of(element)]
          end]
        end

        def log_unwind((uuid, step), error)
          @logger.log_unwind(stack_uuid: uuid, step: step, exception_class: ClassName.of(error),
                             raised_at: RaiseSite.of(error), missing: RaiseSite.missing(error))
        end

        def arg_classes(args)
          return unless @tier >= 2 && args

          args.map { |arg| ClassName.of_value(arg) }
        end

        def receiver_id(receiver)
          ClassName.id_of(receiver) if @tier >= 3
        end

        def arg_ids(args)
          return unless @tier >= 3 && args

          args.map { |arg| ClassName.id_of(arg) }
        end
      end
    end
  end
end
