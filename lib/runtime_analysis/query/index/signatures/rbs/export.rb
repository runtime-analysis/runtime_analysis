# frozen_string_literal: true

require_relative "library"
require_relative "types"
require_relative "overload"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Rbs
          class Export
            attr_reader :skipped

            def initialize(env)
              @env = env
              @types = Types.new(env)
              @skipped = []
            end

            def to_h
              @env.class_decls.keys.sort_by(&:to_s).filter_map { |type_name| named_entry(type_name) }.to_h
            end

            private

            def named_entry(type_name)
              entry = entry(type_name)
              [Types.plain(type_name), entry] if entry.fetch("methods").any? || entry.fetch("class_methods").any?
            rescue StandardError => e
              @skipped << "#{type_name}: #{e.class}"
              nil
            end

            def builder
              @builder ||= Library.definition_builder(@env)
            end

            def entry(type_name)
              instance = own(builder.build_instance(type_name), type_name)
              singleton = own(builder.build_singleton(type_name), type_name)
              { "ancestors" => ancestors(type_name), **parents(type_name), "methods" => returns(instance),
                "class_methods" => returns(singleton) }
            end

            def ancestors(type_name)
              names = builder.ancestor_builder.instance_ancestors(type_name).ancestors.map(&:name)
              (names - [type_name]).map { |name| Types.plain(name) }
            end

            def parents(type_name)
              above = builder.ancestor_builder.one_instance_ancestors(type_name).super_class
              { "superclass" => above && Types.plain(above.name), "extends" => extended(type_name) }.compact
            end

            def extended(type_name)
              modules = builder.ancestor_builder.one_singleton_ancestors(type_name).extended_modules
              modules.map { |each| Types.plain(each.name) } unless modules.empty?
            end

            def own(definition, type_name)
              definition.methods.except(:new).select { |_name, method| method.defined_in == type_name }
            end

            def returns(methods)
              methods.filter_map do |name, method|
                overloads = method.method_types.map { |each| Overload.new(each, @types).to_a }
                [name.to_s, overloads.uniq] if overloads.all?
              end.to_h
            end
          end
        end
      end
    end
  end
end
