# frozen_string_literal: true

# no-unit-test: asserted through the rows a recording is read back as in call_site_logger_spec.rb.

module RuntimeAnalysis
  module Native
    class CallSiteLogger
      module Rows
        # rubocop:disable Metrics/ParameterLists -- hot path: a row object would be allocated for every recorded call
        def log_call(stack_uuid:, step:, path:, call_file:, call_line:, arg_classes: nil, receiver_id: nil,
                     arg_ids: nil)
          stream = stream_for(step)
          dropped_before = stream.sink.dropped
          define(stream, path) if undefined?(stream, path)
          write_call(stream, dropped_before, [stack_uuid, step, path.id, intern(stream, call_file), int(call_line),
                                              *arg_tail(stream, arg_classes, receiver_id, arg_ids)])
        end
        # rubocop:enable Metrics/ParameterLists

        def log_return(stack_uuid:, step:, return_class:, return_id:, elements: nil)
          stream = ensure_stream
          write(stream, RETURN, [stack_uuid, step, intern(stream, return_class), return_id,
                                 *element_tail(stream, elements)])
        end

        def element_tail(stream, elements)
          return nil unless elements

          count, pairs = elements
          [count, *pairs.first(MAX_ARGS).flat_map { |name, id| [intern(stream, name), id] }]
        end

        def log_kwargs(stack_uuid:, step:, kwarg_classes:, kwarg_ids: nil)
          stream = ensure_stream
          write(stream, KWARGS, kwarg_row(stream, stack_uuid, step, kwarg_classes, kwarg_ids))
        end

        def kwarg_row(stream, stack_uuid, step, kwarg_classes, kwarg_ids)
          [stack_uuid, step, kwarg_ids ? 3 : 2, kwarg_classes.size,
           *kwarg_entries(stream, kwarg_classes, kwarg_ids)]
        end

        def kwarg_entries(stream, kwarg_classes, kwarg_ids)
          kwarg_classes.first(MAX_ARGS).flat_map do |name, klass|
            pair = [intern(stream, name.to_s), intern(stream, klass)]
            kwarg_ids ? pair << kwarg_ids.fetch(name) : pair
          end
        end

        def log_unwind(stack_uuid:, step:, exception_class:, raised_at: nil, missing: nil)
          stream = ensure_stream
          site = RAISE_IDS.of(raised_at, missing) { |string| intern(stream, string) }
          write(stream, UNWIND, [stack_uuid, step, intern(stream, exception_class), *site])
        end

        def log_entry(stack_uuid:, entry_point:)
          stream = ensure_stream
          write(stream, ENTRY, [stack_uuid, intern(stream, entry_point)])
        end

        def log_inner_entry(stack_uuid:, identity:)
          stream = ensure_stream
          write(stream, INNER_ENTRY, [stack_uuid, intern(stream, identity)])
        end

        # rubocop:disable Metrics/ParameterLists -- hot path: a row object would be allocated for every probed value
        def log_value(stack_uuid:, step:, role:, key:, how:, print:)
          stream = ensure_stream
          write(stream, VALUE,
                [stack_uuid, step, role, role == KEYWORD_VALUE ? intern(stream, key.to_s) : key, how, print])
        end
        # rubocop:enable Metrics/ParameterLists

        def log_answered(stack_uuid:, step:, name:)
          stream = ensure_stream
          write(stream, ANSWERED, [stack_uuid, step, intern(stream, name)])
        end

        def name_id(handle, name)
          stream = ensure_stream
          return unless stream.sink.handle == handle

          intern(stream, name)
          stream.dict[name]
        end

        private

        def arg_tail(stream, arg_classes, receiver_id, arg_ids)
          return tier3_tail(stream, arg_classes.to_a, receiver_id, arg_ids) unless receiver_id.nil?

          tier2_tail(stream, arg_classes) if arg_classes && !arg_classes.empty?
        end

        def tier2_tail(stream, classes)
          [2, classes.size, *classes.first(MAX_ARGS).map { |name| intern(stream, name) }]
        end

        def tier3_tail(stream, classes, receiver_id, arg_ids)
          stored = classes.first(MAX_ARGS).zip(arg_ids)
          [3, classes.size, receiver_id, *stored.flat_map { |name, id| [intern(stream, name), id] }]
        end

        def int(value)
          value || -1
        end
      end
    end
  end
end
