# frozen_string_literal: true

module RuntimeAnalysis
  module Trace
    module Mechanism
      WrapperShape = Struct.new(:params, :forward, :passes)

      class WrapperShape
        COPIED = %i[req keyreq block].freeze
        FORWARD = new("...", "...", "")
        SPLAT = new("*__args, **__kwargs, &", "*__args, **__kwargs, &", ", *__args, **__kwargs")

        def self.for(name, parameters, tier:)
          return SPLAT if name == :method_missing
          return exact(parameters, tier) if copyable?(parameters)

          tier >= 2 ? SPLAT : FORWARD
        end

        def self.copyable?(parameters)
          parameters && named_once?(parameters.map { |_, pname| pname }) &&
            parameters.all? { |kind, _| COPIED.include?(kind) }
        end

        def self.named_once?(names) = names.all? && names == names.uniq

        def self.exact(parameters, tier)
          positional = names_of(parameters, :req)
          keywords = names_of(parameters, :keyreq)
          passed = positional + keywords.map { |pname| "#{pname}: #{pname}" }
          new(signature(positional, keywords), [*passed, "&"].join(", "), tier >= 2 ? passes(passed) : "")
        end

        def self.names_of(parameters, kind) = parameters.filter_map { |each, pname| pname if each == kind }
        def self.signature(positional, keywords) = [*positional, *keywords.map { |pname| "#{pname}:" }, "&"].join(", ")
        def self.passes(passed) = passed.map { |value| ", #{value}" }.join
      end
    end
  end
end
