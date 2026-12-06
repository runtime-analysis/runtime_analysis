# frozen_string_literal: true

require "runtime_analysis/recording"

module RuntimeAnalysis
  module Query
    module Index
      class Reading
        module Rows
          DICT, RECORD, RETURN, KWARGS, UNWIND, ENTRY, PATH, CALL, ANSWERED, FORMAT, INNER_ENTRY, VALUE =
            %i[dict call_before_paths return kwargs unwind entry path call answered format inner_entry value]
            .map { |name| Recording.opcode(name) }
          RSPEC_LOCATION_PREFIX = "./"

          DECODERS = { DICT => :decode_dict, RECORD => :decode_call, RETURN => :decode_return,
                       KWARGS => :decode_kwargs, UNWIND => :decode_unwind, ENTRY => :decode_entry,
                       PATH => :decode_path, CALL => :decode_path_call, ANSWERED => :decode_answered,
                       FORMAT => :decode_format, INNER_ENTRY => :decode_inner_entry,
                       VALUE => :decode_value }.freeze
          KWARG = 2
          BY_VALUE = 1

          module_function

          def decode(row, dict)
            decoder = DECODERS[row.first]
            public_send(decoder, row, dict) if decoder
          end

          def decode_format((_, version), _dict) = Recording.check_format(version)

          def decode_dict((_, id, string), dict)
            dict.define(id, string)
            nil
          end

          def decode_call((_, tree, step, file, line, *rest), dict)
            Call.new(uuid: dict.tree(tree), step: step, call_file: dict.resolve(file),
                     call_line: dict.resolve_line(line), container: frame(rest.shift(5), dict),
                     callee: frame(rest.shift(5), dict), **tail(rest, dict))
          end

          def decode_path((_, id, parent, *rest), dict)
            callee = frame(rest.shift(5), dict)
            dict.define_path(id, parent, callee, *site(rest, dict))
            nil
          end

          def decode_path_call((_, tree, step, path, *rest), dict)
            path_call(dict.tree(tree), step, dict.path(path), site(rest.shift(2), dict), tail(rest, dict))
          end

          def site((file, line), dict)
            [dict.resolve(file), dict.resolve_line(line)]
          end

          def path_call(uuid, step, path, (file, line), tail)
            Call.new(uuid: uuid, step: step, call_file: file, call_line: line, path: path,
                     container: path.container(file, line), callee: path.callee, **tail)
          end

          def decode_unwind((_, tree, step, klass, file, line, missing, receiver), dict)
            Unwind.new(uuid: dict.tree(tree), step: step, klass: dict.resolve(klass), file: named(file, dict),
                       line: (line if line&.positive?), missing: named(missing, dict), receiver: named(receiver, dict))
          end

          def named(id, dict)
            dict.resolve(id) if id && id >= 0
          end

          def decode_entry((_, tree, identity), dict)
            Entry.new(uuid: dict.tree(tree), identity: dict.resolve(identity).delete_prefix(RSPEC_LOCATION_PREFIX))
          end

          def decode_inner_entry((_, tree, identity), dict)
            InnerEntry.new(uuid: dict.tree(tree), identity: dict.resolve(identity))
          end

          def decode_value((_, tree, step, role, key, how, print), dict)
            return unless print

            Value.new(uuid: dict.tree(tree), step: step, role: role, key: role == KWARG ? dict.resolve(key) : key,
                      print: [how == BY_VALUE, print])
          end

          def decode_answered((_, tree, step, name), dict)
            Answered.new(uuid: dict.tree(tree), step: step, name: dict.resolve(name))
          end

          def frame((klass, class_method, name, file, line), dict)
            Frame.new(dict.resolve(klass), class_method, dict.resolve(name), dict.resolve(file),
                      dict.resolve_line(line))
          end

          def tail((tier, argc, *rest), dict)
            case tier
            when 2 then { tier: 2, argc: argc, args: classes(rest, dict) }
            when 3 then { tier: 3, argc: argc, receiver_oid: rest.shift, args: pairs(rest, dict) }
            else { tier: 1, args: [] }
            end
          end

          def classes(ids, dict)
            ids.map { |id| Arg.new(dict.resolve(id)) }
          end

          def pairs(fields, dict)
            fields.each_slice(2).map { |klass, oid| Arg.new(dict.resolve(klass), oid) }
          end

          def decode_return((_, tree, step, klass, oid, _count, *elements), dict)
            Return.new(uuid: dict.tree(tree), step: step, klass: dict.resolve(klass), oid: oid,
                       elements: pairs(elements, dict))
          end

          def decode_kwargs((_, tree, step, tier, count, *fields), dict)
            Kwargs.new(uuid: dict.tree(tree), step: step, tier: tier, kw_argc: count,
                       kwargs: kwarg_list(fields, tier >= 3 ? 3 : 2, dict))
          end

          def kwarg_list(fields, width, dict)
            fields.each_slice(width).map { |name, klass, oid| Kwarg.new(dict.resolve(name), dict.resolve(klass), oid) }
          end
        end
      end
    end
  end
end
