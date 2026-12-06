# frozen_string_literal: true

require "runtime_analysis/query/tools/base"
require_relative "method_lookup"
require "runtime_analysis/query/tools/origins"
require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Tools
      class WhatItReceives < Base
        tool "what_it_receives", "The observed shape of each argument at a method's call sites."
        argument :method, "Method as Klass#name or Klass.name", required: true, positional: true
        argument :by_caller, "Break the classes down per calling method", type: :boolean

        Parameter = Struct.new(:label, :shape, :given)
        SITE_COLUMNS = [{ name: "class" }, { name: "call site" }, { name: "calls" }].freeze
        CALLER_COLUMNS = [{ name: "caller" }, { name: "argument" }, { name: "classes" }, { name: "calls" }].freeze

        def call(method:, by_caller: false)
          identity = MethodLookup.resolve(graph, method)
          nodes = graph.nodes_of(identity)
          taken = parameters(identity, nodes)
          doc = taken.reduce(document(identity, summary(nodes))) { |said, parameter| describe(said, parameter, nodes) }
          by_caller ? callers(doc, nodes, taken) : doc
        end

        private

        def shapes
          @shapes ||= Index.shapes(graph)
        end

        def summary(nodes)
          sites = nodes.map { |node| site(node) }.uniq.size
          "#{plural(nodes.size, "call")} \u00b7 #{plural(sites, "call site")}"
        end

        def parameters(identity, nodes)
          names = parameter_names(identity)
          positions(nodes).map { |position| positional(identity, position, names.at(position)) } +
            kwarg_names(nodes).map { |name| keyword(identity, name) }
        end

        def positions(nodes)
          nodes.map { |node| node.call.args.size }.max.times
        end

        def kwarg_names(nodes)
          nodes.flat_map { |node| kwargs_of(node).map(&:name) }.uniq
        end

        def kwargs_of(node)
          node.kwargs ? node.kwargs.kwargs : []
        end

        def positional(identity, position, name)
          Parameter.new(arg_label(position, name), shapes.argument_shape(identity, position),
                        ->(node) { node.call.args.at(position)&.klass })
        end

        def keyword(identity, name)
          Parameter.new("#{name}:", shapes.kwarg_shape(identity, name),
                        ->(node) { kwargs_of(node).find { |kwarg| kwarg.name == name }&.klass })
        end

        def arg_label(position, name)
          name ? "#{name} (arg #{position + 1})" : "arg #{position + 1}"
        end

        def describe(doc, parameter, nodes)
          doc.text(parameter.label).table([{ name: "k" }, { name: "v" }], details(parameter.shape))
          sites(doc, parameter, nodes).text("  \u00b7 #{Origins.phrase(nodes)}")
        end

        def sites(doc, parameter, nodes)
          parameter.shape.classes.size > 1 ? doc.table(SITE_COLUMNS, sites_by_class(nodes, parameter.given)) : doc
        end

        def sites_by_class(nodes, given)
          sent = nodes.filter_map { |node| [given.call(node), site(node)] if given.call(node) }
          rarest_first(sent.tally, sent.map(&:first).tally).map { |(klass, at), calls| ["  #{klass}", at, calls] }
        end

        def rarest_first(sites, totals)
          sites.sort_by.with_index { |((klass, _), calls), met| [totals.fetch(klass), klass, -calls, met] }
        end

        def details(shape)
          rows = [["  classes", Origins.classes(shape.classes)], ["  receives", received(shape)]]
          never = never_sent(shape)
          rows << ["  never", never] if never
          rows
        end

        NEVER_SHOWN = 6

        def never_sent(shape)
          classes = app_classes(shape)
          return nil unless classes.size == 1

          unsent = unsent_methods(classes.first, shape.messages.keys)
          abbreviate(unsent) unless unsent.empty?
        end

        def app_classes(shape)
          shape.classes.keys.reject { |klass| klass.start_with?("RSpec::") }
        end

        def unsent_methods(klass, sent)
          static.public_methods_of(klass).reject(&:class_method).map(&:name) - sent - ["initialize"]
        end

        def abbreviate(names)
          shown = names.first(NEVER_SHOWN).map { |name| "##{name}" }
          shown << "\u2026 #{names.size - NEVER_SHOWN} more" if names.size > NEVER_SHOWN
          shown.join(" ")
        end

        def received(shape)
          shape.messages.empty? ? "(no app messages)" : Origins.messages(shape.messages)
        end

        def callers(doc, nodes, taken)
          rows = busiest_first(nodes).flat_map { |caller, made| caller_rows(caller, made, taken) }
          doc.text("by caller").table(CALLER_COLUMNS, rows)
        end

        def busiest_first(nodes)
          nodes.group_by { |node| node.container.identity }.sort_by.with_index { |(_, made), met| [-made.size, met] }
        end

        def caller_rows(caller, made, taken)
          taken.filter_map do |parameter|
            classes = made.filter_map(&parameter.given).tally
            [caller, parameter.label, Origins.classes(classes), classes.values.sum] unless classes.empty?
          end
        end
      end
    end
  end
end
