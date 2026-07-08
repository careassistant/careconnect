# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::BookingHelpers do
  let(:includer) { Class.new { include ReAct::Tools::BookingHelpers } }
  let(:helper) { includer.new }

  describe "#parse_datetime" do
    it "parses a valid ISO8601 date-time" do
      expect(helper.parse_datetime("2026-07-14T10:00:00+08:00")).to eq(Time.zone.parse("2026-07-14T10:00:00+08:00"))
    end

    it "returns nil for an unparseable value" do
      expect(helper.parse_datetime("not a date")).to be_nil
    end
  end

  describe "#find_booking" do
    let!(:carl) { create(:customer_record) }
    let!(:alice) { create(:provider_profile) }
    let(:monday) { Date.current.next_occurring(:monday) }
    let!(:booking) { Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10)) }

    it "finds a booking by its hashid" do
      expect(helper.find_booking(booking.hashid)).to eq(booking)
    end

    it "returns nil for an unknown code" do
      expect(helper.find_booking("QZZZZZ")).to be_nil
    end
  end
end
