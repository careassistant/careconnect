# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::Schedule, type: :model do
  describe ".mark_unavailable!" do
    let(:provider) { create(:provider_profile, name: "Sched Prov") }

    it "creates a once, end-of-day, active absence schedule titled by reason" do
      s = described_class.mark_unavailable!(provider: provider, reason: :sick, date: Date.new(2026, 5, 31))

      expect(s).to be_persisted
      expect(s.owner).to eq(provider)
      expect(s.title).to eq("Sick")
      expect(s.occurrence).to eq("once")
      expect(s.status).to eq("occured")
      expect(s.starts_at.to_date).to eq(Date.new(2026, 5, 31))
      expect(s.ends_at.hour).to eq(23) # end-of-day anchor
    end

    it "maps each reason to its title" do
      %i[absent sick emergency_leave].each do |reason|
        s = described_class.mark_unavailable!(provider: create(:provider_profile, name: "Provider #{reason}"), reason: reason)
        expect(s.title).to eq(described_class::ABSENCE_TITLES[reason])
      end
    end

    it "is idempotent for the same provider, reason, and date" do
      described_class.mark_unavailable!(provider: provider, reason: :sick, date: Date.new(2026, 5, 31))
      expect do
        described_class.mark_unavailable!(provider: provider, reason: :sick, date: Date.new(2026, 5, 31))
      end.not_to change { provider.schedules.where(title: "Sick").count }
    end

    it "raises on an unknown reason" do
      expect { described_class.mark_unavailable!(provider: provider, reason: :vacation) }.to raise_error(KeyError)
    end
  end
end
