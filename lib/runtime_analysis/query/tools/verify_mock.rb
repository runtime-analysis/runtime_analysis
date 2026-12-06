# frozen_string_literal: true

require_relative "base"
require_relative "origins"
require_relative "stubs"
require "runtime_analysis/query/index"

module RuntimeAnalysis
  module Query
    module Tools
      class VerifyMock < Base
        tool "verify_mock", "Stubs whose return the real collaborator never produced, from recorded runs."
        argument :spec, "A spec file or directory", positional: true

        def call(spec: "spec")
          stubs = Stubs.new(static, project).under(spec)
          doc = document("verify_mock #{spec}")
          stubs.each { |resolved| check(doc, resolved) }
          doc.instance_variable_set(:@summary, summary(stubs.size, doc))
          doc
        end

        private

        def shapes
          @shapes ||= Index.shapes(graph)
        end

        def summary(total, doc)
          errors = doc.findings.count { |f| f.severity == :error }
          unverified = doc.findings.count { |f| f.severity == :info }
          "#{plural(total, "stub")} \u00b7 #{plural(errors, "false positive")} \u00b7 #{unverified} unverified"
        end

        def check(doc, resolved)
          shape = shapes.return_shape(resolved.identity)
          return unverified(doc, resolved) if shape.empty?

          false_positive(doc, resolved, shape) unless matches?(resolved.stub.returns, shape)
        end

        def false_positive(doc, resolved, shape)
          doc.finding(severity: :error, message: "stub #{resolved.identity} is a false positive",
                      location: location(resolved.stub), detail: detail(resolved, shape), fix: fix(resolved, shape))
        end

        def unverified(doc, resolved)
          doc.finding(severity: :info, message: "stub #{resolved.identity} is unverified: the real method never ran",
                      location: location(resolved.stub))
        end

        def location(stub)
          Report.location(file: stub.file, line: stub.line)
        end

        def matches?(value, shape)
          return true if value.nil? || value.unknown?

          class_seen?(value.klass, shape.classes.keys) && elements_match?(value, shape)
        end

        def elements_match?(value, shape)
          return true if shape.elements.empty?

          unseen_elements(value, shape).empty?
        end

        def unseen_elements(value, shape)
          value.elements.uniq.reject { |klass| klass == "unknown" || class_seen?(klass, shape.elements.classes.keys) }
        end

        def class_seen?(klass, observed)
          observed.any? { |seen| seen == klass || seen.end_with?("::#{klass}") }
        end

        def detail(resolved, shape)
          value = resolved.stub.returns
          ["your stub returns #{value.source} #{describe_value(value)}",
           "the real one returns #{describe_shape(shape, holders(resolved))}",
           Origins.phrase(graph.nodes_of(resolved.identity)),
           *mismatch_line(value, shape)]
        end

        def describe_value(value)
          value.elements.empty? ? value.klass : "#{value.klass}<#{value.elements.join(", ")}>"
        end

        def describe_shape(shape, holders)
          classes = Origins.classes(shape.classes)
          return "#{classes}#{later_messages(shape)}" unless elements?(shape)

          "#{collection(classes, shape, holders)} #{receives(shape.elements)}"
        end

        def collection(classes, shape, holders)
          return "#{article(classes)} whose elements receive" if shape.classes.one?

          "#{classes}, and the elements of the #{holders.join(" or ")} receive"
        end

        def later_messages(shape)
          ", which receives #{receives(shape)}" unless shape.messages.empty?
        end

        def holders(resolved)
          holding = graph.nodes_of(resolved.identity).select { |node| holds_elements?(node) }
          Origins.ordered(holding.map { |node| node.return.klass }.tally).map(&:first)
        end

        def holds_elements?(node)
          node.returned? && node.return.elements.any?
        end

        def elements?(shape)
          !shape.elements.messages.empty?
        end

        def receives(shape)
          shape.message_names.map { |name| "##{name}" }.join(", ")
        end

        def article(noun)
          "#{noun.start_with?(/[AEIOU]/) ? "an" : "a"} #{noun}"
        end

        def mismatch_line(value, shape)
          unseen = elements?(shape) ? unseen_elements(value, shape) : []
          return if unseen.empty?

          "#{unseen.map { |klass| article(klass) }.join(" or ")} was never seen answering any of them"
        end

        def fix(resolved, shape)
          target = elements?(shape) ? element_target(resolved, shape) : shape.classes.keys.join(" or ")
          "return #{target}, as the real method did"
        end

        def element_target(resolved, shape)
          collections = holders(resolved).map { |klass| article(klass) }.join(" or ")
          "#{collections} of #{shape.elements.classes.keys.join(" or ")}"
        end
      end
    end
  end
end
