# frozen_string_literal: true

# no-unit-test: asserted through trace/nil_origin/provenance_spec.rb, which builds objects in and
# before a request, and stubbed there for the lifetimes Rails gives.

module RuntimeAnalysis
  module Trace
    class NilOrigin
      module Lifetime
        KNOWN = { "AbstractController::Base" => :request, "Singleton" => :process }.freeze

        module_function

        def of(class_name)
          above = NilOrigin.constant(class_name)&.ancestors or return nil
          recorded?(above) ? :recorded : named(above)
        end

        def recorded?(above)
          above.any? { |mod| Trace.wraps?(mod) && mod.private_method_defined?(:initialize) }
        end

        def named(above)
          KNOWN.find { |name, _life| above.any? { |mod| mod.name == name } }&.last
        end
      end
    end
  end
end
