# frozen_string_literal: true

# no-unit-test: asserted through sorbet_spec.rb, which records a class with sigs under sorbet-runtime.

module RuntimeAnalysis
  module Trace
    class Installer
      module Sorbet
        def self.install
          return unless defined?(T::Private::Methods) && T::Private::Methods.respond_to?(:_on_method_added)

          T::Private::Methods.singleton_class.prepend(self)
        end

        def self.defined(args, options)
          owner = args.size == 3 ? args.fetch(1) : args.first
          singleton = owner.singleton_class? || options[:is_singleton_method]
          owner = owner.attached_object if owner.singleton_class?
          Trace.on_defined(owner, args.last, class_method: singleton)
        end

        def _on_method_added(*args, **options)
          Sorbet.defined(args, options) if Trace.enabled?
          super
        end
      end
    end
  end
end
