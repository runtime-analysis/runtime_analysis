# frozen_string_literal: true

# no-unit-test: asserted through trace/nil_origin/stored_spec.rb, shape by shape.

module RuntimeAnalysis
  module Trace
    class NilOrigin
      class Receiver
        Known = Struct.new(:klass, :id)
        HELD = ::Kernel.instance_method(:instance_variable_get)
        DEPTH = 4

        def self.known(klass, id) = Known.new(klass, id)

        def initialize(world, source)
          @world = world
          @source = source
        end

        def of(shape, call, nil_passes:)
          @nil_passes = nil_passes
          known(shape, call, 0)
        end

        private

        def known(shape, call, depth)
          return nil if depth > DEPTH
          return Known.new(frame(call).first, call.receiver) if shape.nil?

          __send__(shape.first, shape, call, depth) if %i[ivar local call].include?(shape.first)
        end

        def ivar(shape, call, depth)
          assigned_by(shape.fetch(1), call, depth) || held(shape.fetch(1), call) || named(shape.fetch(1))
        end

        def held(name, call)
          object = Stored.alive(call.receiver) or return nil
          value = HELD.bind_call(object, name)
          recorded(Recorder.class_names.of(value), Recorder.class_names.id_of(value))
        end

        def assigned_by(name, call, depth)
          made, assigned = assignment(name, call)
          return unless made

          by = @world.tree.call(made.tree, made.step)
          assigned.param ? given(assigned.param, by) : shaped(assigned.shape, by, depth)
        end

        def shaped(shape, call, depth)
          known(shape, call, depth + 1) if shape
        end

        def assignment(name, call)
          @world.objects.calls_on(call.receiver, ROW_CALL, call.tree, call.step).reverse_each do |made|
            found = assigned_in(made).find { |assigned| assigned.ivar == name && assigned.always }
            return [made, found] if found
          end
          nil
        end

        def assigned_in(made)
          _klass, name, file, line = @world.paths.frame_of(made.path)
          @source.assigned_in(file, line, name)
        end

        def local(shape, call, depth)
          passed(shape.fetch(1), call, depth) || named(shape.fetch(1))
        end

        def passed(name, call, depth)
          _klass, method, file, line = frame(call)
          param = @source.param(file, line, method, name)
          param ? given(param, call) : shaped(@source.local_shape(file, line, method, name), call, depth)
        end

        def given(param, call)
          klass, id = value(param, call)
          recorded(klass, id)
        end

        def recorded(klass, id)
          Known.new(klass, id) if klass && (@nil_passes || !klass.eql?(NIL))
        end

        def value(param, call)
          values = @world.given
          param.keyword ? values.keywords(call)[param.name.to_s] : values.arguments(call).at(param.index)
        end

        def call(shape, call, depth)
          returned(shape.fetch(1), call) || through(shape, call, depth) || named(shape.fetch(1))
        end

        def returned(name, call)
          made = call.children.select { |child| answered?(child, name) }.last
          Known.new(*@world.given.result(made)) if made
        end

        def answered?(child, name)
          child.returned && !child.returned_nil && frame(child).fetch(1).to_s == name
        end

        def through(shape, call, depth)
          owner = known(shape.fetch(2), call, depth + 1) or return nil
          model = @world.index.model(owner.klass)&.dig("assocs", shape.fetch(1), "model")
          Known.new(model) if model
        end

        def named(name)
          word = name.delete_prefix("@").split("_").map(&:capitalize).join
          Known.new(@world.index.model_named(word))
        end

        def frame(call) = @world.paths.frame_of(call.path)
      end
    end
  end
end
