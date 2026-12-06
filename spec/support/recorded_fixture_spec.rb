# frozen_string_literal: true

RSpec.describe RecordedFixture do
  it "hands over the source of the domain it records" do
    expect(described_class.source).to eq File.read(File.join(File.dirname(described_class.dir), "app/fx.rb"))
  end
end
