# frozen_string_literal: true

# no-unit-test: its wording is asserted in trace/nil_origin/provenance_spec.rb.

module RuntimeAnalysis
  module Trace
    class NilOrigin
      class Told
        MOST = 5

        def initialize(root)
          @root = root
        end

        def set(sets, ending)
          lines = sets.map { |read, found| "#{read.klass} #{verb(found)} #{reason(found)} at #{site(found)}" }
          through(lines).merge({ origin: origin(sets.last.last) }, behind(ending))
        end

        def through(lines)
          { kind: "set_in_request", because: "the same #{lines.first}", set_through: (lines if lines.size > 1) }
        end

        def behind(ending)
          ending.instance_of?(Array) ? { candidates: candidates(ending) } : {}
        end

        def ended(read, ending, source)
          return listed(ending) if ending.instance_of?(Array)
          return never(read, ending.built) if Provenance.never?(ending)

          lived(read, ending, source)
        end

        private

        def origin(found)
          { file: relative(found.made.file), line: found.made.line, reason: reason(found).delete_suffix(",") }
        end

        def listed(met)
          origin = assigned_at(met.first) if sure?(met)
          { kind: "set_in_request", candidates: candidates(met), origin: origin }
        end

        def candidates(met) = met.first(MOST).map { |found| candidate(found) }

        def sure?(met)
          only = met.first.assigned
          met.size == 1 && only.nil_literal && only.always
        end

        def assigned_at(found)
          { file: relative(found.frame.fetch(2)), line: found.assigned.line,
            reason: "#{identity(found.frame)} assigns nil to #{found.assigned.ivar}" }
        end

        def lived(read, life, source)
          return unbuilt(read) if life == :not_built
          return {} unless life

          life == :request ? each_request(read, idle(read, source)) : once(read, idle(read, source))
        end

        def unbuilt(read)
          { kind: "process_memory", because: "this request has no call that built this #{read.klass}" }
        end

        def each_request(read, idle)
          { kind: "never_assigned", candidates: idle.lines, origin: idle.origin,
            because: "this #{read.klass} is built for each request, " \
                     "and no recorded method that ran on it assigns #{read.ivar}" }
        end

        def once(read, idle)
          { kind: "process_memory", candidates: idle.lines, origin: idle.origin,
            because: "this #{read.klass} is built once for the process, " \
                     "and no call of this request assigned #{read.ivar}" }
        end

        def idle(read, source) = Idle.new(read, source, @root)

        class Idle
          def initialize(read, source, root)
            @read = read
            @source = source
            @file = read.file.delete_prefix("#{root}/")
            @found = source.assigners(read.file, read.klass, read.ivar)
          end

          def lines
            said = @found.first(MOST).map do |name, line|
              "#{@read.klass}##{name} assigns #{@read.ivar} (#{@file}:#{line}) and did not run in this request"
            end
            said unless said.empty?
          end

          def origin
            return unless @found.size == 1

            name, assigned = @found.first
            line, said = @source.declared(@read.file, name)
            reason = line ? "`#{said}` did not run #{name}" : "#{name} did not run"
            { file: @file, line: line || assigned, reason: reason }
          end
        end

        def never(read, built)
          { kind: "never_assigned",
            because: "the same #{read.klass} was built at #{place(built.file, built.line)}, " \
                     "and no recorded method that ran on it assigns #{read.ivar}" }
        end

        def candidate(found)
          return "#{said(found)} at #{site(found)}" if found.given

          "#{identity(found.frame)} assigns #{what(found)}, and ran on this object at #{site(found)}"
        end

        def what(found)
          assigned = found.assigned
          "#{"nil to " if assigned.nil_literal}#{assigned.ivar} (#{place(found.frame.fetch(2), assigned.line)})"
        end

        def said(found)
          found.writer? ? "`#{found.name}` was called with nil" : "it #{verb(found)} #{reason(found)}"
        end

        def verb(found) = found.builder? ? "was" : "had"

        def reason(found)
          return "`#{found.name}` called with nil" if found.writer?

          found.builder? ? "built #{handed(found)}" : "`#{found.name}` called #{handed(found)}"
        end

        def handed(found)
          name = found.assigned.param.name
          { nil: "with nil for `#{name}`", default: "without `#{name}`, which defaults to nil," }.fetch(found.given)
        end

        def identity(frame) = Named.called(frame)

        def site(found) = place(found.made.file, found.made.line)

        def place(file, line) = "#{relative(file)}:#{line}"

        def relative(file) = file.delete_prefix("#{@root}/")
      end
    end
  end
end
