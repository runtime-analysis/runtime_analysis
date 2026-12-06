# frozen_string_literal: true

# no-unit-test: asserted through trace/nil_origin/stored_spec.rb.

require_relative "stored"

module RuntimeAnalysis
  module Trace
    class NilOrigin
      class Beyond
        def initialize(world, source)
          @world = world
          @source = source
          @stored = Stored.new(world.index)
          @receiver = Receiver.new(world, source)
        end

        def of(node, call, raised)
          found = call ? returned(call) : raised_on(node, raised)
          (found || {}).merge(index: @world.index.status)
        end

        def received(call)
          job?(call) ? job(call).given(call.nil_arg) : {}
        end

        def behind(set)
          found = handed(set) or return {}
          return found.merge(index: @world.index.status) if only_carried_by_request?(found)

          { upstream: { kind: found[:kind], reason: found.fetch(:because) }.compact, index: @world.index.status }
        end

        def returned_to(set)
          kind, name = argument(set)
          call = @world.tree.call(set.made.tree, set.made.step)
          nil_before(call, name) if kind == :call && call.parent
        end

        private

        def only_carried_by_request?(found) = found[:kind] == "stored_null"

        def raised_on(node, raised)
          shape = @source.receiver_at(*raised)
          local = shape.fetch(1) if shape&.first == :local
          (local ? of_local(node, local) : unrecorded_attribute(shape, node)) || site(raised, node, shape)
        end

        def of_local(node, local)
          _klass, name, file, line = frame(node)
          left_out(node, local) || unrecorded_attribute(@source.local_shape(file, line, name, local), node)
        end

        def left_out(node, local)
          job(node).left_out(local, node) if job?(node)
        end

        def job(call) = Job.new(@source, frame(call), @world)

        def job?(call)
          klass, name = frame(call)
          call.parent.nil? && @world.entry == "#{klass}##{name}"
        end

        def site(raised, node, shape)
          found = @world.index.sites(*raised)
          indexed_site(found.first, node, shape) if found.map { |one| one.fetch("kind") }.uniq.size == 1
        end

        def indexed_site(one, node, shape)
          return way(one) unless one.key?("model")

          @stored.cause(read_from_self(one.fetch("model"), node, shape), one["attr"]) unless read_from(shape, node)
        end

        def read_from_self(model, node, shape)
          Receiver.known(model, (node.receiver if shape.nil? && frame(node).first == model))
        end

        def read_from(shape, node)
          owner(shape, node)&.klass if shape&.first == :call
        end

        def owner(shape, call) = @receiver.of(shape.fetch(2), call, nil_passes: shape.include?(:safe))

        def returned(call)
          _klass, name, file, line = frame(call)
          unrecorded_attribute(@source.returned_shape(file, line, name), call) || indexed(Named.called(frame(call)))
        end

        def unrecorded_attribute(shape, call)
          return unless shape && shape.first == :call

          found = owner(shape, call) or return nil
          @stored.cause(found, shape.fetch(1))
        end

        def indexed(identity)
          found = @world.index.returns(identity)
          kept = found.find { |one| one.fetch("kind") == "process_memory" } || (found.first if one_kind?(found))
          way(kept) if kept
        end

        def one_kind?(found)
          found.map { |one| one.values_at("kind", "sub_kind") }.uniq.size == 1
        end

        def way(found)
          says = found.fetch("says")
          { kind: found.fetch("kind"), sub_kind: found["sub_kind"], because: says,
            origin: { file: found.fetch("file"), line: found["at"] || found.fetch("line"), reason: says } }
        end

        class Job
          KIND = { kind: "outside_taxonomy", sub_kind: "crossed_boundary" }.freeze

          def initialize(source, frame, world)
            @source = source
            @frame = frame
            @world = world
          end

          def given(index)
            _klass, name, file, line = @frame
            param = @source.param_at(file, line, name, index) or return {}
            KIND.merge(because: "the job was given nil for `#{param.name}`: it was nil when the job was enqueued, " \
                                "in another request or process")
          end

          def left_out(local, call)
            _klass, name, file, line = @frame
            param = @source.param(file, line, name, local)
            unsent(local, file, line) if param&.default_nil && !passed?(param, call)
          end

          private

          def unsent(local, file, line)
            KIND.merge(because: "the job was run without `#{local}`, which defaults to nil: " \
                                "it was enqueued before the parameter was there",
                       origin: { file: relative(file), line: line, reason: "`#{local}` defaults to nil" })
          end

          def relative(file) = file.delete_prefix("#{@world.root}/")

          def passed?(param, call)
            return @world.given.keywords(call).key?(param.name.to_s) if param.keyword

            param.index < @world.given.arguments(call).size
          end
        end

        def handed(set)
          by = returned_to(set)
          by ? returned(by) : read_by_caller(set)
        end

        def read_by_caller(set)
          caller = @world.tree.call(set.made.tree, set.made.step).parent
          unrecorded_attribute(argument(set), caller) if caller
        end

        def argument(set)
          called = set.builder? ? "new" : set.name.to_s
          @source.argument_at(set.made.file, set.made.line, called, set.assigned.param)
        end

        def nil_before(call, name)
          first = call.parent.children.select { |made| nil_for?(made, call, name) }.last
          Trail.descent(first).last.last if first
        end

        def nil_for?(made, call, name)
          made.returned_nil && made.step < call.step && made.line == call.line && frame(made).fetch(1).to_s == name
        end

        def frame(call) = @world.paths.frame_of(call.path)
      end
    end
  end
end
