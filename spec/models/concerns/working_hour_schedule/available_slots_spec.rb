# frozen_string_literal: true

require "rails_helper"

RSpec.describe WorkingHourSchedule::AvailableSlots do
  let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
  let(:monday) { Date.current.next_occurring(:monday) }

  before { create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 12, slots: 1) }

  describe "#call" do
    it "returns every open hourly slot within the working hour block" do
      slots = described_class.new(owner: alice, date: monday).call
      expect(slots).to eq([9, 10, 11].map { |h| monday.in_time_zone.change(hour: h).iso8601 })
    end

    it "excludes a slot already at capacity" do
      Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: 10))

      slots = described_class.new(owner: alice, date: monday).call

      expect(slots).not_to include(monday.in_time_zone.change(hour: 10).iso8601)
    end

    it "returns an empty array when the owner has no working hours that weekday" do
      tuesday = monday + 1.day

      slots = described_class.new(owner: alice, date: tuesday).call

      expect(slots).to eq([])
    end

    it "returns an empty array when every hour is at capacity" do
      [9, 10, 11].each do |h|
        Calendar::Event.book!(customer: create(:customer_record), provider: alice, starts_at: monday.in_time_zone.change(hour: h))
      end

      slots = described_class.new(owner: alice, date: monday).call

      expect(slots).to eq([])
    end
  end
end
