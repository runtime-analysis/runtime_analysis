# frozen_string_literal: true

# no-unit-test: asserted through installer_spec.rb, which asks the installer for each of these.

require_relative "reflection"
require_relative "class_builders"
require_relative "registry"
require_relative "body_sync"

module RuntimeAnalysis
  module Trace
    class Installer
      module Answers
        def unpatched_method(mod, name) = Reflection.raw_instance_method(mod, name)
        def source_location(method) = Reflection.source_location(method)
        def default_builders = ClassBuilders.default.dup
        def registry_after(previous) = Registry.after(previous)
        def called_names(directories) = CalledNames.in(directories)
        def watch_builders(builders, listener) = ClassBuilders.watch(builders, listener)
        def body_sync = BodySync
      end
    end
  end
end
