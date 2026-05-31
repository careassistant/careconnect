# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::MarkProviderUnavailable do
  subject(:tool) { described_class.new }

  it "is a non-trusted write tool" do
    expect(described_class.read?).to be(false)
    expect(described_class.write?).to be(true)
    expect(described_class.trusted?).to be(false)
  end

  it "marks the provider unavailable today and returns a summary" do
    provider = create(:provider_profile, name: "Jane Doe")
    result   = tool.execute(provider_code: provider.code, reason: "sick")
    expect(provider.reload.unavailable_on?(Date.current)).to be(true)
    expect(result[:provider]).to eq(provider.code)
    expect(result[:reason]).to eq("sick")
    expect(result[:date]).to eq(Date.current.iso8601)
    expect(result[:summary]).to include("Jane Doe")
  end

  it "accepts each reason and an explicit ISO date" do
    provider = create(:provider_profile, name: "Pedro Cruz")
    tool.execute(provider_code: provider.code, reason: "emergency_leave", date: "2026-05-20")
    expect(provider.unavailable_on?(Date.new(2026, 5, 20))).to be(true)
  end

  it "rejects an unknown reason" do
    provider = create(:provider_profile, name: "Maria Santos")
    result   = tool.execute(provider_code: provider.code, reason: "vacation")
    expect(result[:error]).to eq("invalid_reason")
    expect(result[:allowed]).to include("absent", "sick", "emergency_leave")
  end

  it "returns provider_not_found when the provider code is unknown" do
    expect(tool.execute(provider_code: "P-NOPE", reason: "absent")).to eq({error: "provider_not_found"})
  end

  it "returns invalid_date for an unparseable date" do
    provider = create(:provider_profile, name: "Liza Reyes")
    result   = tool.execute(provider_code: provider.code, reason: "absent", date: "not-a-date")
    expect(result[:error]).to eq("invalid_date")
  end
end
