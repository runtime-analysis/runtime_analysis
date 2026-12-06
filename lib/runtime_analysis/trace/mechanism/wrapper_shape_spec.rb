# frozen_string_literal: true

require "runtime_analysis/trace/mechanism/wrapper_shape"

module RuntimeAnalysis
  module Trace
    module Mechanism
      class WrapperShape
        RSpec.describe WrapperShape do
          def shape(tier: 1, name: :place, &definition)
            described_class.for(name, Class.new(&definition).instance_method(name).parameters, tier: tier)
          end

          it "copies required parameters, positional and keyword, and passes a block on anonymously" do
            expect(shape { def place(item, count, at:) = [item, count, at] })
              .to have_attributes(params: "item, count, at:, &", forward: "item, count, at: at, &", passes: "")
          end

          it "hands the copied parameters to enter from tier 2" do
            expect(shape(tier: 2) { def place(item, at:) = [item, at] }.passes).to eq ", item, at: at"
          end

          it "forwards a method with an optional parameter at tier 1, and takes a splat from tier 2" do
            expect(shape { def place(item, count = 1) = [item, count] }).to equal FORWARD
            expect(shape(tier: 2) { def place(item, count = 1) = [item, count] }).to equal SPLAT
          end

          it "takes a block alone for a method with no parameters, and keywords alone where there are only those" do
            expect(shape { def place = nil }).to have_attributes(params: "&", forward: "&", passes: "")
            expect(shape { def place(at:) = at }).to have_attributes(params: "at:, &", forward: "at: at, &")
          end

          it "does at every tier above 2 what it does at tier 2" do
            expect(shape(tier: 3) { def place(item, at:) = [item, at] }.passes).to eq ", item, at: at"
            expect(shape(tier: 4) { def place(item, count = 1) = [item, count] }).to equal SPLAT
          end

          it "forwards for a parameter that is taken apart, beside one that has a name" do
            expect(shape { def place((item, count), at) = [item, count, at] }).to equal FORWARD
          end

          it "forwards for a parameter without a name" do
            expect(shape(name: :name=) { attr_writer :name }).to equal FORWARD
          end

          it "forwards for a name used twice" do
            expect(shape { def place(_, _) = nil }).to equal FORWARD
          end

          it "forwards when the parameters are not known" do
            expect(described_class.for(:place, nil, tier: 1)).to equal FORWARD
          end

          it "takes a splat for method_missing at every tier" do
            missing = shape(name: :method_missing) do
              def method_missing(name, *) = name
              def respond_to_missing?(*) = true
            end
            expect(missing).to equal SPLAT
          end
        end
      end
    end
  end
end
