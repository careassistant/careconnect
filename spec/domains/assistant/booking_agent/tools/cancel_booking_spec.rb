# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BookingAgent::Tools::CancelBooking do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class.trusted?).to be false }
  end

  describe "#execute" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }

    let!(:booking) do
      Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10))
    end

    it "cancels a tentative booking" do
      described_class.new.execute(booking_code: booking.hashid)
      expect(booking.reload).to be_status_cancelled
    end

    it "returns booking_code, customer_code, summary" do
      result = described_class.new.execute(booking_code: booking.hashid)

      expect(result[:booking_code]).to eq(booking.hashid)
      expect(result[:customer_code]).to eq(carl.code)
      expect(result[:summary]).to match(/Carl Booking/)
    end

    it "returns not_found for an unknown booking_code" do
      result = described_class.new.execute(booking_code: "QZZZZZ")
      expect(result).to include(error: "not_found")
    end

    it "returns not_cancellable for a non-tentative booking (e.g. already cancelled)" do
      booking.status_cancelled!
      result = described_class.new.execute(booking_code: booking.hashid)

      expect(result[:error]).to eq("not_cancellable")
      expect(result[:current_status]).to eq("cancelled")
    end
  end
end
