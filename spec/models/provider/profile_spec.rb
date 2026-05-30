# frozen_string_literal: true

require "rails_helper"

RSpec.describe Provider::Profile, type: :model do
  describe "daily guarantee minimum" do
    it "defaults to ₱500" do
      provider = create(:provider_profile)
      expect(provider.daily_guarantee_minimum).to eq(Money.new(500_00, "PHP"))
    end

    it "is configurable per provider" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 750_00)
      expect(provider.daily_guarantee_minimum).to eq(Money.new(750_00, "PHP"))
    end
  end

  describe "#late_on?" do
    let(:provider) { create(:provider_profile) }

    it "is false when no late marker exists" do
      expect(provider.late_on?(Date.new(2026, 5, 31))).to be(false)
    end

    it "is true after the provider is marked late" do
      Calendar::Event.mark_late!(provider: provider, date: Date.new(2026, 5, 31))
      expect(provider.late_on?(Date.new(2026, 5, 31))).to be(true)
    end
  end

  describe ".search" do
    it "matches by exact code" do
      target = create(:provider_profile)
      _other = create(:provider_profile)
      expect(described_class.search(target.code)).to include(target)
    end

    it "matches by case-insensitive partial name" do
      target = create(:provider_profile, name: "Dr. Maria Santos")
      other  = create(:provider_profile, name: "Dr. Juan Cruz")
      expect(described_class.search("maria")).to include(target)
      expect(described_class.search("maria")).not_to include(other)
    end

    it "returns none for empty query" do
      create(:provider_profile)
      expect(described_class.search("")).to be_empty
    end
  end
end
