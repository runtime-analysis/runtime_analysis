# frozen_string_literal: true

# no-unit-test: asserted through trace/nil_origin_spec.rb, which asks NilOrigin for each of these.

module RuntimeAnalysis
  module Trace
    class NilOrigin
      module Answers
        def configure(configuration)
          self.index = Index.configured(configuration)
        end

        def facts(error, logger, paths, root:)
          error = nil_error(error) or return nil
          held = logger.held(most) or return nil
          new(error, held, paths, root: root).facts(Lifetime.public_method(:of))
        end

        def most = MOST
        def hops = HOPS
      end
    end
  end
end
