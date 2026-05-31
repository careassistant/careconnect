# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::MarkProviderLate do
  subject(:tool) { described_class.new }

  it "is a non-trusted write tool" do
    expect(described_class.read?).to be(false)
    expect(described_class.write?).to be(true)
    expect(described_class.trusted?).to be(false)
  end

  it "marks the provider late for today and returns a summary" do
    provider = create(:provider_profile, name: "Jane Doe")

    result = tool.execute(provider_code: provider.code)

    expect(provider.reload.late_on?(Date.current)).to be(true)
    expect(result[:provider]).to eq(provider.code)
    expect(result[:date]).to eq(Date.current.iso8601)
    expect(result[:summary]).to include("Jane Doe")
  end

  it "accepts an explicit ISO date" do
    provider = create(:provider_profile, name: "Pedro Cruz")

    tool.execute(provider_code: provider.code, date: "2026-05-20")

    expect(provider.late_on?(Date.new(2026, 5, 20))).to be(true)
  end

  it "returns an error when the provider code is unknown" do
    expect(tool.execute(provider_code: "P-NOPE")).to eq({error: "provider_not_found"})
  end

  it "returns an error for an unparseable date" do
    provider = create(:provider_profile, name: "Maria Santos")
    result   = tool.execute(provider_code: provider.code, date: "not-a-date")
    expect(result[:error]).to eq("invalid_date")
  end

  it "returns an error when the marker fails validation" do
    provider = create(:provider_profile, name: "Liza Reyes")
    allow(Calendar::Event).to receive(:mark_late!)
      .and_raise(ActiveRecord::RecordInvalid.new(Calendar::Event.new))

    result = tool.execute(provider_code: provider.code)

    expect(result[:error]).to eq("invalid")
  end
end
