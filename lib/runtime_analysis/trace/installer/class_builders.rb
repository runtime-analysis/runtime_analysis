# frozen_string_literal: true

module RuntimeAnalysis
  module Trace
    class Installer
      module ClassBuilders
        DEFAULT = [[::Data, :define], [::Struct, :new]].freeze

        @watchers = {}
        @watched = []

        class << self
          def default = DEFAULT

          def watch(builders, listener)
            @listener = listener
            @watched = Array(builders)
            @watched.each { |builder| @watchers[builder] ||= place(builder) }
          end

          def watcher?(mod)
            @watchers.value?(mod)
          end

          def built(builder, klass, names, asked_from)
            return unless Trace.enabled? && @watched.include?(builder)

            asked_from.each { |site| @listener.on_built(klass, names, site) }
          end

          private

          def place(builder)
            Module.new.tap do |watcher|
              report_from(watcher, builder)
              builder.first.singleton_class.prepend(watcher)
            end
          end

          def report_from(watcher, builder)
            watcher.define_method(builder.last) do |*args, **kwargs, &block|
              asked_from = caller_locations(1, 1)
              super(*args, **kwargs, &block).tap { |built| ClassBuilders.built(builder, built, args, asked_from) }
            end
          end
        end
      end
    end
  end
end
