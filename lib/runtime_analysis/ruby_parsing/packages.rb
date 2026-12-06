# frozen_string_literal: true

module RuntimeAnalysis
  module RubyParsing
    module Packages
      module_function

      def installed(name) = Gem::Specification.stubs_for(name)

      def satisfying?(version, wanted) = Gem::Requirement.new(wanted).satisfied_by?(version)

      def specification(name, version, &) = Gem::Specification.new(name, version, &)

      def specification_at(path) = Gem::Specification.load(path)
    end
  end
end
