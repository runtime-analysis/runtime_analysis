# frozen_string_literal: true

require "runtime_analysis/native"

module RuntimeAnalysis
  module Trace
    module Mechanism
      class Wrapper
        def initialize
          @modules = {}
          @owned = {}
        end

        def wrap(target, name, id:, probed: false)
          visibility = own_visibility(target, name)
          mod = module_for(target)
          define(mod, name, id, probed)
          mod.__send__(visibility, name)
        end

        def unwrap(target, name, beneath:)
          mod = @modules.fetch(target)
          drop(mod, name, beneath) if beneath
          mod.remove_method(name)
        end

        def target_of(mod)
          @owned.fetch(mod)
        end

        def needs_extension? = true

        def own?(mod)
          @owned.key?(mod)
        end

        def wrapped?(target)
          @modules.key?(target)
        end

        def resync_visibility(target)
          mod = @modules.fetch(target)
          wrapped_names(mod).each { |name| mod.__send__(own_visibility(target, name), name) }
        end

        private

        def wrapped_names(mod)
          mod.instance_methods + mod.private_instance_methods
        end

        def module_for(target)
          @modules[target] ||= prepend_new(target)
        end

        def prepend_new(target)
          Module.new.tap do |mod|
            target.prepend(mod)
            @owned[mod] = target
          end
        end

        def define(mod, name, id, *)
          Native.wrapper.install(mod, name, id)
        end

        def drop(mod, name, beneath)
          Native.wrapper.displace(mod, name, beneath)
        end

        def own_visibility(target, name)
          return :private if target.private_method_defined?(name, false)

          target.protected_method_defined?(name, false) ? :protected : :public
        end
      end
    end
  end
end
