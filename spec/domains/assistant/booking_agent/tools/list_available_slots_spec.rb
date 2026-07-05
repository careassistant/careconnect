# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BookingAgent::Tools::ListAvailableSlots do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
  end

  describe "#execute" do
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 12, slots: 1)
    end

    it "returns every open hourly slot within the working hour block" do
      result = described_class.new.execute(provider_code: alice.code, date: monday.iso8601)

      expect(result[:provider_code]).to eq(alice.code)
      expect(result[:date]).to eq(monday.iso8601)
      expect(result[:slots]).to eq(
        [9, 10, 11].map { |h| monday.in_time_zone.change(hour: h).iso8601 }
      )
    end

    it "excludes a slot already at capacity" do
      Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: 10))

      result = described_class.new.execute(provider_code: alice.code, date: monday.iso8601)

      expect(result[:slots]).not_to include(monday.in_time_zone.change(hour: 10).iso8601)
      expect(result[:slots]).to include(monday.in_time_zone.change(hour: 9).iso8601)
    end

    it "returns provider_not_found for an unknown provider_code" do
      result = described_class.new.execute(provider_code: "PZZZZZ", date: monday.iso8601)
      expect(result).to include(error: "provider_not_found")
    end

    it "returns invalid_date for an unparseable date" do
      result = described_class.new.execute(provider_code: alice.code, date: "not a date")
      expect(result).to include(error: "invalid_date")
    end

    it "returns no_working_hours when the provider has none on that weekday" do
      tuesday  = monday + 1.day
      result   = described_class.new.execute(provider_code: alice.code, date: tuesday.iso8601)
      expect(result).to include(error: "no_working_hours")
    end

    it "returns no_slots_available when every hour is at capacity" do
      [9, 10, 11].each do |h|
        Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: h))
      end

      result = described_class.new.execute(provider_code: alice.code, date: monday.iso8601)
      expect(result).to include(error: "no_slots_available")
    end
  end
end
