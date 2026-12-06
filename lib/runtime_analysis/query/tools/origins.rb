# frozen_string_literal: true

module RuntimeAnalysis
  module Query
    module Tools
      module Origins
        module_function

        def phrase(nodes)
          trees = nodes.map(&:tree).uniq
          placed = "from #{count(examples(trees), "spec example")} and #{count(trees.count(&:run?), "app run")}"
          unknown = trees.count(&:unknown?)
          unknown.zero? ? placed : "#{placed} and #{unplaced(unknown, "call tree")}"
        end

        def unplaced(number, noun)
          "#{count(number, noun)} with no entry point"
        end

        def examples(trees)
          trees.select(&:spec?).map(&:entry_point).uniq.size
        end

        def count(number, noun)
          "#{number} #{noun}#{"s" unless number == 1}"
        end

        def split(nodes)
          trees = nodes.map(&:tree)
          [trees.count(&:spec?), trees.count(&:run?), trees.count(&:unknown?)]
        end

        def messages(hash)
          ordered(hash).map { |name, _| "##{name}" }.join(" ")
        end

        def classes(hash)
          ordered(hash).map { |name, count| hash.size > 1 ? "#{name} #{count}" : name }.join(" \u00b7 ")
        end

        def ordered(hash)
          hash.sort_by { |name, count| [-count, name] }
        end
      end
    end
  end
end
