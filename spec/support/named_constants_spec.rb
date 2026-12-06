# frozen_string_literal: true

require "support/named_constants"
require "support/held_models"
require "support/errors_only_app"

module RuntimeAnalysis
  module Host
    RSpec.describe NamedConstants do
      describe "the module a held request's models are written in" do
        include_context "with models recorded in a held request"

        let(:mechanism) { :native }
        let(:models) { { "issuer" => "class Issuer\n  def label = nil\nend\n" } }

        it "hands a model over by its name" do
          expect(fx[:Issuer].name).to eq "#{space}::Issuer"
        end

        it "still records what a model handed over by name does" do
          expect(origin { fx[:Issuer].new.label.strip }).to include(called: "strip", request: "GET /report")
        end
      end

      describe "the errors-only app" do
        include ErrorsOnlyApp

        it "hands over the error it raises by its name" do
          expect(app[:Gone].name).to eq "#{app_name}::Gone"
        end

        it "raises that error for a missing record" do
          expect(get(app, "/gone")).to be_a app[:Gone]
        end
      end
    end
  end
end
