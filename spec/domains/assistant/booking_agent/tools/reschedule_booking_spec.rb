# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BookingAgent::Tools::RescheduleBooking do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class.trusted?).to be false }
  end

  describe "#execute" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }
    let(:new_time) { monday.in_time_zone.change(hour: 14) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
    end

    let!(:booking) do
      Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
    end

    it "moves the booking to the new time, keeping the original duration" do
      other_customer = create(:customer_record, name: "Dee Other")
      other_provider = create(:provider_profile, :without_default_working_hours, name: "Dana Reyes")
      create(:calendar_working_hour, owner: other_provider, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)

      original_starts_at           = monday.in_time_zone.change(hour: 9)
      non_default_duration_booking = Calendar::Event.book!(
        customer: other_customer, provider: other_provider, starts_at: original_starts_at, ends_at: original_starts_at + 45.minutes
      )

      described_class.new.execute(booking_code: non_default_duration_booking.hashid, starts_at: new_time.iso8601)

      non_default_duration_booking.reload
      expect(non_default_duration_booking.starts_at).to eq(new_time)
      expect(non_default_duration_booking.ends_at).to eq(new_time + 45.minutes)
    end

    it "accepts a new duration_minutes" do
      described_class.new.execute(booking_code: booking.hashid, starts_at: new_time.iso8601, duration_minutes: 30)

      expect(booking.reload.ends_at).to eq(new_time + 30.minutes)
    end

    it "returns booking_code, starts_at, ends_at, summary" do
      result = described_class.new.execute(booking_code: booking.hashid, starts_at: new_time.iso8601)

      expect(result[:booking_code]).to eq(booking.hashid)
      expect(result[:starts_at]).to eq(new_time.iso8601)
      expect(result[:summary]).to match(/Carl Booking/)
    end

    it "returns not_found for an unknown booking_code" do
      result = described_class.new.execute(booking_code: "QZZZZZ", starts_at: new_time.iso8601)
      expect(result).to include(error: "not_found")
    end

    it "returns not_reschedulable for a non-tentative booking" do
      booking.status_cancelled!
      result = described_class.new.execute(booking_code: booking.hashid, starts_at: new_time.iso8601)

      expect(result[:error]).to eq("not_reschedulable")
      expect(result[:current_status]).to eq("cancelled")
    end

    it "returns invalid_datetime for an unparseable starts_at" do
      result = described_class.new.execute(booking_code: booking.hashid, starts_at: "not a date")
      expect(result).to include(error: "invalid_datetime")
    end

    it "returns a structured invalid error when the new slot is at capacity" do
      other_customer = create(:customer_record)
      Calendar::Event.book!(customer: other_customer, provider: alice, starts_at: new_time)

      result = described_class.new.execute(booking_code: booking.hashid, starts_at: new_time.iso8601)

      expect(result[:error]).to eq("invalid")
      expect(result[:message]).to be_present
    end
  end
end
