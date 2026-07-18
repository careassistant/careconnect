# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::CheckInBooking do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable (additive, low-stakes arrival marking)" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:today_starts_at) { Time.zone.now.change(hour: 14) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Date.current.wday, opening: 9, closing: 17, slots: 1)
    end

    let!(:booking) { Calendar::Event.book!(customer: carl, provider: alice, starts_at: today_starts_at) }

    it "checks in a tentative booking scheduled today" do
      result = tool.call(context: tool_context, booking_code: booking.hashid)

      expect(result).to be_success
      booking.reload
      expect(booking).to be_status_upcoming
      expect(booking.checkin_at).to be_present
      expect(result.value![:booking_code]).to eq(booking.hashid)
      expect(result.value![:customer_code]).to eq(carl.code)
      expect(result.value![:checkin_at]).to eq(booking.checkin_at.iso8601)
      expect(result.value![:summary]).to match(/Carl Booking/)
    end

    it "broadcasts the customer, provider, session, and booking" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_provider)
      allow(tool).to receive(:broadcast_session)
      allow(tool).to receive(:broadcast_booking)

      tool.call(context: tool_context, booking_code: booking.hashid)

      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_provider).with(alice)
      expect(tool).to have_received(:broadcast_session).with(booking)
      expect(tool).to have_received(:broadcast_booking).with(booking)
    end

    it "returns a failure for an unknown booking_code" do
      result = tool.call(context: tool_context, booking_code: "QZZZZZ")
      expect(result).to eq(Failure[:tool_error, "no booking found for code 'QZZZZZ'"])
    end

    it "returns a failure for a non-tentative booking" do
      booking.status_cancelled!
      result = tool.call(context: tool_context, booking_code: booking.hashid)
      expect(result).to eq(Failure[:tool_error, "booking '#{booking.hashid}' is cancelled, not check-in eligible"])
    end

    it "returns a failure for a booking scheduled on another day" do
      future_date    = (Date.current + 3.days).in_time_zone
      alice.working_hours.create!(wday: future_date.wday, opening: 9, closing: 17, slots: 1)
      future_booking = Calendar::Event.book!(
        customer: create(:customer_record),
        provider: alice,
        starts_at: future_date.change(hour: 10)
      )

      result = tool.call(context: tool_context, booking_code: future_booking.hashid)
      expect(result).to eq(
        Failure[:tool_error, "booking '#{future_booking.hashid}' is scheduled for #{future_date.to_date}, not today"]
      )
    end
  end
end
