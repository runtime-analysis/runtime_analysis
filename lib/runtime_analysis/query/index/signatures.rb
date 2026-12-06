# frozen_string_literal: true

require "json"
require_relative "signatures/active_support"
require_relative "signatures/layers"
require_relative "signatures/lineage"
require_relative "signatures/overloads"
require_relative "signatures/sorbet"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        FILE = File.expand_path("signatures/core.json", __dir__)
        RECORDED_AS = { "nil" => "NilClass" }.freeze

        def self.declared_in(root, **) = Sources.new(root, **)

        def self.sig?(node) = Sorbet.sig?(node)

        def self.core
          @core ||= new(JSON.parse(File.read(FILE)).fetch("classes"))
        end

        def initialize(classes, additions = ActiveSupport.returns)
          @classes = classes
          @additions = additions
          @lineage = Lineage.new(classes)
        end

        def names
          @classes.keys
        end

        def settled(constant, within:) = Written.settled(Written.within(constant, within), self)

        def include?(name)
          @classes.key?(name)
        end

        def with(classes)
          self.class.new(Layers.merged(@classes, classes), @additions)
        end

        def returns(klass, name, **call)
          found = @lineage.of(klass).filter_map { |owner| declared(owner, name, call) }.first
          found && named(found, klass)
        end

        def class_returns(klass, name, **call)
          overloads = @lineage.of_class(klass).filter_map { |owner, part| @classes.dig(owner, part, name) }.first
          overloads && named(Overloads.chosen(overloads, **call), klass)
        end

        def parameters(klass, name, class_method: false)
          places = @lineage.of_parameters(klass, class_method)
          found = places.filter_map { |owner, part| @classes.dig(owner, part, name) }.first
          found && taking(found, klass)
        end

        private

        def declared(owner, name, call)
          overloads = @classes.dig(owner, "methods", name)
          overloads ? Overloads.chosen(overloads, **call) : @additions.dig(owner, name)
        end

        def taking(parameters, klass)
          { "positional" => parameters.fetch("positional").map { |type| known(type, klass) },
            "keywords" => parameters.fetch("keywords").transform_values { |type| known(type, klass) } }
        end

        def named(type, klass)
          type.map { |each| each.instance_of?(Array) ? holding(each, klass) : plain(each, klass) }
        end

        def holding((name, *held), klass)
          [name, *held.map { |type| known(type, klass) }]
        end

        def known(type, klass)
          type && named(type, klass)
        end

        def plain(name, klass)
          name == "self" ? klass : RECORDED_AS.fetch(name, name)
        end
      end
    end
  end
end

require_relative "signatures/sources"
