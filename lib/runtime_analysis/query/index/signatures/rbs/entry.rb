# frozen_string_literal: true

# no-unit-test: asserted through ../rbs_spec.rb and project_spec.rb, which read the declarations each entry gives.

require_relative "library"
require_relative "types"
require_relative "overload"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Rbs
          class Entry
            PARTS = { instance: [%w[methods params]], singleton: [%w[class_methods class_params]],
                      singleton_instance: [%w[methods params], %w[class_methods class_params]] }.freeze
            READERS = { method: :method, reader: :reader, writer: :writer, accessor: :accessor, include: :included,
                        prepend: :included, extend: :extended, alias: :aliased }.freeze

            def initialize(types)
              @types = types
              @entry = { "ancestors" => [], "extends" => [], "methods" => {}, "class_methods" => {},
                         "params" => {}, "class_params" => {} }
            end

            def to_h
              @entry
            end

            def read(declaration)
              inherit(declaration)
              aliases_last(declaration.members).each { |member| __send__(READERS.fetch(Library.kind(member)), member) }
            end

            private

            def aliases_last(members)
              aliases, others = members.partition { |member| Library.kind(member) == :alias }
              [*others, *aliases].select { |member| READERS.key?(Library.kind(member)) }
            end

            def inherit(declaration)
              above = declaration.super_class if declaration.respond_to?(:super_class)
              @entry["superclass"] = @types.named(above.name) if above
            end

            def method(member)
              overloads = member.overloads.map { |each| Overload.new(each.method_type, @types) }
              PARTS.fetch(member.kind).each { |methods, params| declare(member.name.to_s, overloads, methods, params) }
            end

            def declare(name, overloads, methods, params)
              returns = overloads.map(&:to_a)
              taken = overloads.first.parameters
              @entry.fetch(methods)[name] = returns.uniq if returns.all?
              @entry.fetch(params)[name] = taken if taken
            end

            def reader(member)
              type = @types.of(member.type)
              methods(member)[member.name.to_s] = [[0, 0, 0, nil, type]] if type
            end

            def writer(member)
              type = @types.of(member.type)
              methods(member)["#{member.name}="] = [[0, 1, 1, nil, type]] if type
            end

            def accessor(member)
              reader(member)
              writer(member)
            end

            def methods(member)
              @entry.fetch(member.kind == :singleton ? "class_methods" : "methods")
            end

            def included(member)
              @entry.fetch("ancestors").unshift(@types.named(member.name)) unless member.name.interface?
            end

            def extended(member)
              @entry.fetch("extends").unshift(@types.named(member.name)) unless member.name.interface?
            end

            def aliased(member)
              known = methods(member)[member.old_name.to_s]
              methods(member)[member.new_name.to_s] = known if known
            end
          end
        end
      end
    end
  end
end
