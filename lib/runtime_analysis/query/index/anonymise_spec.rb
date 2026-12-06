# frozen_string_literal: true

require "runtime_analysis/query/index/graph"
require "runtime_analysis/query/index/anonymise"
require "support/recorded_fixture"

module RuntimeAnalysis
  module Query
    module Index
      RSpec.describe Anonymise do
        subject(:model) { described_class.build(Graph.load(RecordedFixture.dir)) }

        let(:secret) { "a secret only this project holds" }
        let(:tokenised) { described_class.tokenise(model, secret: secret) }
        let(:tokens) { tokenised.first }
        let(:map) { tokenised.last }

        def klass_of(a_model)
          a_model.methods.to_h { |meth| [meth.identity, meth.klass] }
        end

        def fan_in(a_model)
          a_model.links.group_by(&:callee).transform_values { |links| links.map(&:caller).uniq.size }
        end

        def coupling(a_model)
          klass = klass_of(a_model)
          edges = a_model.links.reject { |link| crosses_main?(klass, link) || inside?(klass, link) }
          edges.each_with_object(Hash.new(0)) { |link, into| into[pair(klass, link)] += link.calls }
        end

        def crosses_main?(klass, link)
          [klass[link.caller], klass[link.callee]].include?(MAIN)
        end

        def inside?(klass, link)
          klass[link.caller] == klass[link.callee]
        end

        def pair(klass, link)
          [klass[link.caller], klass[link.callee]]
        end

        def envy(a_model)
          klass = klass_of(a_model)
          outward(a_model, klass).filter_map { |caller, counts| envied(caller, klass[caller], counts) }.to_h
        end

        def outward(a_model, klass)
          callers = a_model.links.reject { |link| klass[link.caller] == MAIN }.group_by(&:caller)
          callers.transform_values { |links| by_callee_klass(links, klass) }
        end

        def by_callee_klass(links, klass)
          links.each_with_object(Hash.new(0)) { |link, into| into[klass[link.callee]] += link.calls }
        end

        def envied(caller, own, counts)
          foreign = counts.reject { |klass, _| klass == own }.max_by { |_, count| count }
          [caller, foreign] if foreign && foreign.last > counts.fetch(own, 0)
        end

        it "keeps every method and every call edge" do
          expect([tokens.methods.size, tokens.links.size]).to eq [model.methods.size, model.links.size]
          expect(tokens.links.sum(&:calls)).to eq model.links.sum(&:calls)
        end

        it "lists a method by its names and whether it is a class method, not by where it is defined" do
          expect(model.methods.map(&:to_h).map(&:keys).uniq).to eq [%i[identity klass name class_method]]
          expect(model.methods.to_h { |meth| [meth.identity, meth.class_method] })
            .to include("Fx::Curriculum.for" => true, "Fx::Curriculum#books" => false)
        end

        it "gives a class and a method the tokens anyone holding the secret can work out" do
          expect(map.klasses.fetch("Fx::Curriculum")).to eq "C0d1f8f9dae10427c"
          expect(map.methods).to include("Fx::Curriculum.for" => "C0d1f8f9dae10427c.m5d18de0a34637135",
                                         "Fx::Curriculum#books" => "C0d1f8f9dae10427c#mae1e193a5f6b34c1")
        end

        it "keeps a method's class, name and kind beside its token identity" do
          books = tokens.methods.find { |meth| meth.identity == map.methods.fetch("Fx::Curriculum#books") }
          made = tokens.methods.find { |meth| meth.identity == map.methods.fetch("Fx::Curriculum.for") }

          expect(books.to_h).to include(klass: "C0d1f8f9dae10427c", name: "mae1e193a5f6b34c1", class_method: false)
          expect(made.to_h).to include(klass: "C0d1f8f9dae10427c", name: "m5d18de0a34637135", class_method: true)
        end

        it "leaves no real class or method name in the tokens" do
          real = model.methods.flat_map { |meth| [meth.klass, meth.name] }.reject { |name| name == MAIN }.uniq
          printed = tokens.methods.flat_map { |meth| [meth.identity, meth.klass, meth.name] }.join(" ")

          expect(real).to all(satisfy { |name| !printed.include?(name) })
          expect(tokens.methods.map(&:klass).uniq).to all(match(/\A(C\h{16}|#{Regexp.escape(MAIN)})\z/))
          expect(tokens.methods.map(&:name)).to all(match(/\Am\h{16}\z/))
        end

        it "gives a name the same token whatever else was recorded beside it, so uploads pool" do
          some = model.with(methods: model.methods.first(3), links: [])
          fewer = described_class.tokenise(some, secret: secret).last

          expect(fewer.methods).to eq map.methods.slice(*fewer.methods.keys)
          expect(fewer.klasses).to eq map.klasses.slice(*fewer.klasses.keys)
        end

        it "gives every name another token under another secret, and has no token without one" do
          other = described_class.tokenise(model, secret: "another project's secret").last

          expect(other.klasses.values & map.klasses.values).to be_empty
          expect { described_class.tokenise(model, secret: "") }.to raise_error(ArgumentError, /a secret is needed/)
          expect { described_class.tokenise(model, secret: nil) }.to raise_error(ArgumentError, /a secret is needed/)
        end

        it "puts the secret nowhere in the model or the mapping" do
          expect([tokens.to_h, map.to_h].inspect).not_to include(secret)
        end

        it "lists methods and links in token order, which the order of the names cannot be read from" do
          ends = tokens.links.map { |link| [link.caller, link.callee] }

          expect(tokens.methods.map(&:identity)).to eq tokens.methods.map(&:identity).sort
          expect(ends).to eq ends.sort
        end

        it "keeps the (main) frame that roots entry points" do
          expect(tokens.links.map(&:caller)).to include(a_string_starting_with(MAIN))
        end

        it "computes the same fan-in once the finding is read back through the map" do
          expect(fan_in(model).transform_keys { |id| map.methods.fetch(id) }).to eq fan_in(tokens)
        end

        it "computes the same class coupling, with the same counts, under the map" do
          reread = coupling(model).transform_keys { |(from, to)| [map.klasses.fetch(from), map.klasses.fetch(to)] }

          expect(reread).to eq coupling(tokens)
          expect(coupling(tokens)).not_to be_empty
        end

        it "finds the same feature envy under the map" do
          reread = envy(model).to_h do |id, (klass, count)|
            [map.methods.fetch(id), [map.klasses.fetch(klass), count]]
          end

          expect(reread).to eq envy(tokens)
        end

        it "maps every identity a link uses, so a finding is always readable back" do
          used = (model.links.map(&:caller) + model.links.map(&:callee)).uniq

          expect(used).to all(satisfy { |id| map.methods.key?(id) })
        end
      end
    end
  end
end
