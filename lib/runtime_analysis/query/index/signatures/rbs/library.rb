# frozen_string_literal: true

require "rbs"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Rbs
          module Library
            KINDS = {
              RBS::AST::Members::MethodDefinition => :method, RBS::AST::Members::AttrReader => :reader,
              RBS::AST::Members::AttrWriter => :writer, RBS::AST::Members::AttrAccessor => :accessor,
              RBS::AST::Members::Include => :include, RBS::AST::Members::Prepend => :prepend,
              RBS::AST::Members::Extend => :extend, RBS::AST::Members::Alias => :alias,
              RBS::Types::Bases::Self => :self, RBS::Types::Bases::Instance => :instance,
              RBS::Types::Bases::Bool => :bool, RBS::Types::Bases::Nil => :nil, RBS::Types::Tuple => :tuple,
              RBS::Types::Record => :record, RBS::Types::Proc => :proc, RBS::Types::ClassInstance => :class_instance,
              RBS::Types::Optional => :optional, RBS::Types::Union => :union, RBS::Types::Literal => :literal,
              RBS::Types::Alias => :type_alias, RBS::Types::ClassSingleton => :class_singleton
            }.freeze

            module_function

            def kind(written) = KINDS[written.class]

            def core_root = RBS::EnvironmentLoader::DEFAULT_CORE_ROOT.to_s

            def loader(**) = RBS::EnvironmentLoader.new(**)

            def environment(loader) = RBS::Environment.from_loader(loader).resolve_type_names

            def definition_builder(environment) = RBS::DefinitionBuilder.new(env: environment)

            def lockfile(path, data) = RBS::Collection::Config::Lockfile.from_lockfile(lockfile_path: path, data: data)

            def declarations_in(text) = RBS::Parser.parse_signature(text)
          end
        end
      end
    end
  end
end
