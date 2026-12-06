# frozen_string_literal: true

# no-unit-test: asserted through recorder_spec.rb and trace_spec.rb, which record calls into the app and gems.

module RuntimeAnalysis
  module Trace
    class Recorder
      module Reachability
        FILE = 2
        DEPTH = 4
        HEAD_INTO_GEM = 3

        private

        def reachable?(entry, state)
          depth = entry.fetch(DEPTH)
          depth ? state.within?(depth) : traceable?(entry.fetch(FILE))
        end

        def gem?(entry)
          !entry.fetch(DEPTH).nil?
        end

        def direct?(head, site)
          return true unless head.fetch(HEAD_INTO_GEM)

          file = site.path
          State.current.gem_run == 1 ? traceable?(file) : !gem_depth(file).nil?
        end

        def gem_depth(file)
          @gem_depths ||= {}
          @gem_depths.fetch(file) { |key| @gem_depths[key] = @inclusion.gem_depth(key) }
        end

        def traceable?(file)
          include_cache.fetch(file) { |key| include_cache[key] = @inclusion.include?(key) }
        end

        def include_cache
          @include_cache ||= {}
        end
      end
    end
  end
end
