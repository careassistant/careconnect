# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BookingAgent::Tools::ListBookings do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
  end

  describe "#execute" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    let!(:booking) do
      Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
    end

    it "returns not_found for an unknown customer_code" do
      result = described_class.new.execute(customer_code: "CZZZZZ")
      expect(result).to include(error: "not_found")
    end

    it "returns provider_not_found for an unknown provider_code" do
      result = described_class.new.execute(provider_code: "PZZZZZ")
      expect(result).to include(error: "provider_not_found")
    end

    it "returns missing_filter when neither code is given" do
      result = described_class.new.execute
      expect(result).to include(error: "missing_filter")
    end

    it "lists a customer's bookings" do
      result = described_class.new.execute(customer_code: carl.code)

      expect(result[:total]).to eq(1)
      expect(result[:bookings].first).to include(
        booking_code: booking.hashid,
        customer_code: carl.code,
        provider_code: alice.code,
        status: "tentative"
      )
    end

    it "lists a provider's bookings" do
      result = described_class.new.execute(provider_code: alice.code)
      expect(result[:bookings].map { |b| b[:booking_code] }).to include(booking.hashid)
    end

    it "filters by status" do
      booking.status_cancelled!
      result = described_class.new.execute(customer_code: carl.code, status: "cancelled")

      expect(result[:bookings].map { |b| b[:booking_code] }).to eq([booking.hashid])
    end

    it "returns invalid_status for an unrecognized status filter" do
      result = described_class.new.execute(customer_code: carl.code, status: "bogus")
      expect(result).to include(error: "invalid_status")
    end

    it "returns no_bookings_found when the customer has none" do
      other  = create(:customer_record)
      result = described_class.new.execute(customer_code: other.code)
      expect(result).to include(error: "no_bookings_found")
    end

    it "reports the true total even when it exceeds the capped bookings list" do
      # Anchored on a Saturday so "next Monday" is always +2 days — the 11 extra
      # bookings then span a fixed, small range that never crosses the app's
      # 2-week booking horizon (feature_flags.max_future_date), regardless of
      # which real-world day the suite runs on.
      travel_to Date.current.next_occurring(:saturday) do
        monday = Date.current.next_occurring(:monday)
        11.times do |n|
          Calendar::Event.book!(customer: carl, provider: alice, starts_at: (monday + (n + 1).days).change(hour: 10))
        end
      end

      result = described_class.new.execute(customer_code: carl.code)

      expect(result[:total]).to eq(12)
      expect(result[:bookings].size).to eq(10)
    end
  end
end
