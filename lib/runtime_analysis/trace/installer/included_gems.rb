# frozen_string_literal: true

# no-unit-test: asserted through trace_spec.rb and installer_spec.rb, which record calls into gems.

module RuntimeAnalysis
  module Trace
    class Installer
      module IncludedGems
        def sweep
          gems = @called && @inclusion.gems?
          ObjectSpace.each_object(Module) do |mod|
            overhear(mod)
            sweep_module(mod) if gems
          end
        end

        def sweep_singletons(mod)
          owner = mod.singleton_class? ? mod.attached_object : mod
          ask_host([]) { owner.singleton_methods(false) }.each { |name| on_defined(owner, name, class_method: true) }
        end

        def body_closed(mod, file_of_the_body = caller_locations(2, 1).last.path)
          sweep_singletons(mod) unless Hook.hears_singletons?
          sweep_body(mod) if @inclusion.include?(file_of_the_body)
          resync(mod)
        end

        private

        def reach_of(name, file)
          return :app if @inclusion.include?(file)

          @inclusion.gem_depth(file) if @called&.include?(name)
        end

        def sweep_module(mod)
          return if mod.frozen?

          named_in(mod).each { |name| on_defined(mod, name, class_method: false) }
          sweep_singleton(mod) unless mod.singleton_class?
        end

        def sweep_singleton(mod)
          named_in(mod.singleton_class).each { |name| on_defined(mod, name, class_method: true) }
        end

        def named_in(target)
          own_names(target).select { |name| @called.include?(name) }
        end
      end
    end
  end
end
