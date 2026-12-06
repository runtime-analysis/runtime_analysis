# frozen_string_literal: true

# no-unit-test: asserted through trace_spec.rb and installer_spec.rb, which define methods and call them.

module RuntimeAnalysis
  module Trace
    class Installer
      module Wrapping
        autoload :IvarWrites, File.join(__dir__, "wrapping/ivar_writes")

        KEYWORDS = %i[key keyreq keyrest].freeze

        private

        def watch(capture)
          @probe = Probe.new(capture.probe)
          @ivar_writes = IvarWrites.new if capture.ivars
        end

        def wrap_traced(target, name, class_method, method, reach)
          remember(target, name, method)
          id = register(target, name, class_method, method)
          @registry.limit(id, reach) unless reach == :app
          tell_wrapper(id, name, reach, method)
          wrap(target, name, id)
        end

        def wrap(target, name, id)
          @wrapper.wrap(target, name, id: id, probed: @registry.probed?(id))
          @wrapped.add([target, name])
        end

        def tell_wrapper(id, name, reach, method)
          entry = @registry.fetch(id)
          @registry.salt(id, entry.hash)
          tell_extension(id, reach == :app && !name.equal?(:method_missing) && !@registry.probed?(id), entry)
          watch_ivars(id, method) if @ivar_writes
        end

        if Native.loaded?
          WRAPPER = Native.wrapper

          def tell_extension(id, fast, entry)
            WRAPPER.register(id, fast, entry.fetch(6), entry.fetch(5), entry.fetch(7))
          end

          def watch_ivars(id, method)
            file, line = method.source_location
            WRAPPER.watch_ivars(id, @ivar_writes.of(file, line))
          end
        else
          def tell_extension(_id, _fast, _entry) = nil
          def watch_ivars(_id, _method) = nil
        end

        def register(target, name, class_method, method)
          file, line = location_of(target, name, method)
          id = @registry.register(target, name, class_method: class_method, file: file, line: line)
          @registry.keywords_as_hash(id) unless method.parameters.any? { |kind, _| KEYWORDS.include?(kind) }
          @registry.probe(id) if @probe.covers?(target, name, class_method)
          id
        end
      end
    end
  end
end
