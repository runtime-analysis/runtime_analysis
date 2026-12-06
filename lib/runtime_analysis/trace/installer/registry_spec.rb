# frozen_string_literal: true

require "runtime_analysis/trace/installer/registry"

module RuntimeAnalysis
  module Trace
    class Installer
      RSpec.describe Registry do
        subject(:registry) { described_class.new }
        let(:target) { Class.new }

        it "assigns dense ids from zero" do
          expect(registry.register(target, :a, class_method: false, file: "a.rb", line: 1)).to eq 0
          expect(registry.register(target, :b, class_method: false, file: "a.rb", line: 2)).to eq 1
        end

        it "numbers on from the registry of the recording before it, whose methods it has in no file" do
          registry.register(target, :a, class_method: false, file: "a.rb", line: 1)
          later = described_class.after(registry)

          expect(later.register(target, :b, class_method: false, file: "b.rb", line: 1)).to eq 1
          expect(later.fetch(0)[2]).to be_nil
          expect(later.files).to eq %w[b.rb]
          expect(described_class.after(nil).register(target, :c, class_method: false, file: "c.rb", line: 1)).to eq 0
        end

        it "lists each file a method was registered in once" do
          registry.register(target, :a, class_method: false, file: "a.rb", line: 1)
          registry.register(target, :b, class_method: false, file: "a.rb", line: 2)
          registry.register(target, :c, class_method: false, file: "b.rb", line: 1)

          expect(registry.files).to eq %w[a.rb b.rb]
        end

        it "says where a method was last registered, and nowhere for one it never was" do
          registry.register(target, :a, class_method: false, file: "a.rb", line: 1)
          registry.register(target, :a, class_method: false, file: "b.rb", line: 7)

          expect(registry.site(target, :a)).to eq ["b.rb", 7]
          expect(registry.site(target, :b)).to be_nil
        end

        it "has no entry for an id it has not given out" do
          expect(registry.fetch(0)).to be_nil
        end

        it "stores the definition metadata for lookup" do
          id = registry.register(target, :save, class_method: true, file: "app/x.rb", line: 9)
          expect(registry.fetch(id)).to eq [:save, true, "app/x.rb", 9, nil, false, nil, false]
        end

        it "keeps how deep a method of an included gem is recorded" do
          id = registry.register(target, :camelize, class_method: false, file: "/gems/as/x.rb", line: 4)
          registry.limit(id, 1)

          expect(registry.fetch(id)).to eq [:camelize, false, "/gems/as/x.rb", 4, 1, false, nil, false]
        end

        it "keeps a salt for the method's definition, which the frame key folds in" do
          id = registry.register(Object, :save, class_method: false, file: "app/x.rb", line: 9)
          registry.salt(id, 7)

          expect(registry.fetch(id)[6]).to eq 7
        end

        it "keeps whether a method takes its keywords as a Hash, having no keyword parameters" do
          id = registry.register(target, :create, class_method: false, file: "app/x.rb", line: 3)
          registry.keywords_as_hash(id)

          expect(registry.fetch(id)).to eq [:create, false, "app/x.rb", 3, nil, true, nil, false]
        end

        it "keeps whether the probe names the method" do
          id = registry.register(target, :price, class_method: false, file: "app/x.rb", line: 5)
          registry.probe(id)

          expect(registry.fetch(id)).to eq [:price, false, "app/x.rb", 5, nil, false, nil, true]
        end

        it "says whether the probe names a method" do
          probed = registry.register(target, :price, class_method: false, file: "app/x.rb", line: 5)
          plain = registry.register(target, :total, class_method: false, file: "app/x.rb", line: 6)
          registry.probe(probed)

          expect([registry.probed?(probed), registry.probed?(plain)]).to eq([true, false])
        end

        it "reuses the id and updates the location when a method is redefined" do
          id = registry.register(target, :save, class_method: false, file: "app/x.rb", line: 9)
          again = registry.register(target, :save, class_method: false, file: "app/x.rb", line: 20)

          expect(again).to eq id
          expect(registry.fetch(id)).to eq [:save, false, "app/x.rb", 20, nil, false, nil, false]
        end

        it "keys ids by (target, name) so the same name on different targets is distinct" do
          other = Class.new
          a = registry.register(target, :save, class_method: false, file: "a.rb", line: 1)
          b = registry.register(other, :save, class_method: false, file: "b.rb", line: 1)
          expect(a).not_to eq b
        end
      end
    end
  end
end
