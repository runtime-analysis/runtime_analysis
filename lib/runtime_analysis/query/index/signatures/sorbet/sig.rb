# frozen_string_literal: true

# no-unit-test: asserted through ../sorbet_spec.rb, which reads sigs written each way.

require "runtime_analysis/ruby_parsing"

module RuntimeAnalysis
  module Query
    module Index
      class Signatures
        module Sorbet
          class Sig
            attr_reader :parameters, :result

            def self.written?(node)
              node.name == :sig && RubyParsing.block?(node.block)
            end

            def initialize(node)
              @parameters = {}
              body = node.block.body
              read(body.body.last) if RubyParsing.statements?(body)
            end

            private

            def read(node)
              return unless RubyParsing.call?(node)

              note(node.name, node.arguments&.arguments&.first)
              read(node.receiver)
            end

            def note(name, argument)
              @result = argument if name == :returns
              @parameters = named(argument) if name == :params && RubyParsing.keyword_hash?(argument)
            end

            def named(hash)
              pairs = hash.elements.select { |each| RubyParsing.pair?(each) && RubyParsing.symbol?(each.key) }
              pairs.to_h { |pair| [pair.key.unescaped.to_sym, pair.value] }
            end
          end
        end
      end
    end
  end
end
