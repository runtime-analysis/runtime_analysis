# frozen_string_literal: true

require "pathname"
require "yaml"
require "runtime_analysis/query/index/signatures/rbs"
require_relative "entry"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Rbs
          module Project
            CORE = Library.core_root
            ADDED_TO_EVERY_PROJECT = File.expand_path("../stdlib/stringio", CORE)
            SHIPPED = [CORE, ADDED_TO_EVERY_PROJECT].freeze

            module_function

            def table(root)
              env = environment(Pathname(root))
              env.class_decls.filter_map { |type_name, entry| named(env, Types.plain(type_name), own(entry)) }.sort.to_h
            end

            def own(entry)
              declarations(entry).reject { |each| shipped?(each) }
            end

            def named(env, name, declarations)
              [name, read(declarations, Types.new(env, name))] unless declarations.empty?
            end

            def read(declarations, types)
              entry = Entry.new(types)
              declarations.each { |each| entry.read(each) }
              entry.to_h
            end

            def environment(root)
              loader = Library.loader
              loader.add(path: root / SIG)
              add_collection(loader, root / LOCK)
              Library.environment(loader)
            end

            def add_collection(loader, lock)
              data = YAML.load_file(lock)
              loader.add_collection(Library.lockfile(lock, data))
            rescue StandardError
              nil
            end

            def shipped?(declaration)
              declaration.location.to_s.start_with?(*SHIPPED)
            end

            def declarations(entry)
              entry.respond_to?(:each_decl) ? entry.each_decl : rbs_3_declarations(entry)
            end

            def rbs_3_declarations(entry)
              entry.decls.map(&:decl)
            end
          end
        end
      end
    end
  end
end
