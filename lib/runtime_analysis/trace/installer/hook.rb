# frozen_string_literal: true

# no-unit-test: asserted through trace_spec.rb, whose examples define, copy and remove methods while
# recording, and installer_spec.rb, which also closes class bodies and defines methods nobody hears of.

module RuntimeAnalysis
  module Trace
    class Installer
      module Hook
        PROBE = :__runtime_analysis_probe

        def self.hears_singletons?
          return @hears_singletons unless @hears_singletons.nil?

          @heard = false
          Class.new { def self.__runtime_analysis_probe = nil }
          @hears_singletons = @heard
        end

        def self.heard(name)
          @heard = true if name == PROBE
        end

        def initialize_copy(source)
          Installer.copying { super }
        end

        def dup
          Installer.copying { super }
        end

        def clone(**)
          Installer.copying { super }
        end

        COPIERS = ["Kernel#dup", "Kernel#clone"].freeze

        def self.defining?(heard_from) = !COPIERS.include?(heard_from.label)

        NAMES = %i[method_added singleton_method_added].freeze
        METHOD = ::Kernel.instance_method(:method)
        FROZEN = ::Kernel.instance_method(:frozen?)
        SINGLETON_CLASS = ::Kernel.instance_method(:singleton_class)

        def self.kept_back_from?(mod)
          !FROZEN.bind_call(mod) && NAMES.any? { |name| !Definitions.equal?(METHOD.bind_call(mod, name).owner) }
        end

        def self.keeper_of(mod, class_method:)
          name = NAMES.fetch(class_method ? 1 : 0)
          keeper = METHOD.bind_call(mod, name).owner
          return if Definitions.equal?(keeper)

          keeper.singleton_class? ? "#{keeper.attached_object}.#{name}" : "#{keeper}##{name}"
        end

        def self.go_ahead_in(mod) = SINGLETON_CLASS.bind_call(mod).prepend(Definitions)

        module Definitions
          def method_added(name)
            super
            return unless Trace.enabled? && Hook.defining?(*caller_locations(1, 1))

            Trace.on_defined(self, name, class_method: false)
          end

          def singleton_method_added(name)
            super
            Hook.heard(name)
            Hook.go_ahead_in(self) if NAMES.include?(name)
            Trace.on_defined(self, name, class_method: true) if Trace.enabled?
          end
        end

        include Definitions

        module Unheard
          NAME = ::Module.instance_method(:name)

          KINDS = [false, true].freeze

          def never_wrapped
            closed_bodies.flat_map do |owner, keepers|
              targets_of(owner).flat_map { |target, kind| never_wrapped_in(owner, target, keepers.assoc(kind)) }
            end
          end

          def overhear(mod)
            Hook.go_ahead_in(mod) if ask_host(false) { Hook.kept_back_from?(mod) }
          end

          # rubocop:disable Style/CaseEquality -- host object: is_a? would be a message sent to it
          def one_object?(target) = target.singleton_class? && !(Module === target.attached_object)
          # rubocop:enable Style/CaseEquality

          def sweep_body(mod)
            owner = mod.singleton_class? ? mod.attached_object : mod
            return if one_object?(owner.singleton_class)

            body_closed_of(owner)
            overhear(owner)
            targets_of(owner).each { |target, class_method| discover_own(owner, target, class_method) }
          end

          private

          def settled?(target, name, method)
            @originals[[target, name]] == method && @registry.site(target, name) == location_of(target, name, method)
          end

          def closed_bodies
            @closed_bodies ||= {}
          end

          def body_closed_of(owner)
            return if untouchable?(owner, owner)

            closed_bodies[owner] ||= KINDS.to_h { |class_method| [class_method, Hook.keeper_of(owner, class_method:)] }
          end

          def never_wrapped_in(owner, target, kind_and_keeper)
            own_names(target).filter_map { |name| missed(owner, target, name, kind_and_keeper) }
          end

          def missed(owner, target, name, (class_method, keeper))
            file, line = body_location(what_ruby_would_call_which_is_the_wrapper_of_a_wrapped_method(target, name))
            return unless @inclusion.include?(file)

            { class: NAME.bind_call(owner), method: name, class_method: class_method, file: file, line: line,
              kept_by: keeper }
          end

          def what_ruby_would_call_which_is_the_wrapper_of_a_wrapped_method(target, name) = raw_method(target, name)

          def targets_of(owner) = [[owner, false], [owner.singleton_class, true]]

          def discover_own(owner, target, class_method)
            own_names(target).each { |name| on_defined(owner, name, class_method: class_method) }
          end

          def own_names(target)
            ask_host([]) { target.instance_methods(false) + target.private_instance_methods(false) }
          end
        end

        def self.unheard = Unheard

        def method_removed(name)
          super
          Trace.on_removed(self, name, class_method: false)
        end

        def method_undefined(name)
          super
          Trace.on_removed(self, name, class_method: false)
        end

        def singleton_method_removed(name)
          super
          Trace.on_removed(self, name, class_method: true)
        end

        def singleton_method_undefined(name)
          super
          Trace.on_removed(self, name, class_method: true)
        end
      end
    end
  end
end
