# frozen_string_literal: true

require "openssl"
require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Index
      module Anonymise
        Meth = Struct.new(:identity, :klass, :name, :class_method, keyword_init: true)
        Link = Struct.new(:caller, :callee, :calls, keyword_init: true)

        Model = Data.define(:methods, :links)
        Mapping = Data.define(:methods, :klasses)

        module_function

        def build(graph)
          nodes = graph.trees.flat_map(&:nodes)
          Model.new(methods: methods_in(nodes), links: links_in(nodes))
        end

        def methods_in(nodes)
          frames = nodes.flat_map { |node| [node.container, node.callee] }
          frames.uniq(&:identity).map { |frame| meth_from(frame) }
        end

        def meth_from(frame)
          Meth.new(identity: frame.identity, klass: frame.klass, name: frame.name,
                   class_method: frame.class_method)
        end

        def links_in(nodes)
          nodes.group_by { |node| [node.container.identity, node.callee.identity] }
               .map { |(from, to), group| Link.new(caller: from, callee: to, calls: group.size) }
        end

        def tokenise(model, secret:)
          tokens = Tokens.new(secret)
          rewritten = model.methods.to_h { |meth| [meth.identity, tokens.rewrite(meth)] }
          [Model.new(methods: rewritten.values.sort_by(&:identity), links: relink(model.links, rewritten)),
           tokens.mapping(rewritten)]
        end

        def relink(links, rewritten)
          links.map { |link| token_link(link, rewritten) }.sort_by { |link| [link.caller, link.callee] }
        end

        def token_link(link, rewritten)
          Link.new(caller: rewritten.fetch(link.caller).identity,
                   callee: rewritten.fetch(link.callee).identity, calls: link.calls)
        end

        class Tokens
          TOKEN_BITS = 64
          BITS_PER_HEX_DIGIT = 4
          HEX_DIGITS = TOKEN_BITS / BITS_PER_HEX_DIGIT

          def initialize(secret)
            raise ArgumentError, "a secret is needed to tokenise" if secret.to_s.empty?

            @secret = secret
            @klasses = {}
          end

          def rewrite(meth)
            Meth.new(identity: identity(meth), klass: klass(meth.klass), name: name(meth.name),
                     class_method: meth.class_method)
          end

          def identity(meth)
            "#{klass(meth.klass)}#{meth.class_method ? "." : "#"}#{name(meth.name)}"
          end

          def klass(value)
            return MAIN if value == MAIN

            @klasses[value] ||= "C#{digest("class", value)}"
          end

          def name(value)
            "m#{digest("method", value)}"
          end

          def mapping(rewritten)
            Mapping.new(methods: rewritten.transform_values(&:identity), klasses: @klasses)
          end

          private

          def digest(namespace, value)
            OpenSSL::HMAC.hexdigest("SHA256", @secret, "#{namespace}\0#{value}")[0, HEX_DIGITS]
          end
        end
      end
    end
  end
end
