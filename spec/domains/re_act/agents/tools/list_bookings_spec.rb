# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::ListBookings do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }
    let!(:booking) { Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10)) }

    it "lists a customer's bookings" do
      result = tool.call(context: tool_context, customer_code: carl.code)
      expect(result.value![:total]).to eq(1)
      expect(result.value![:bookings].first).to include(
        booking_code: booking.hashid, customer_code: carl.code, provider_code: alice.code, status: "tentative"
      )
    end

    it "lists a provider's bookings" do
      result = tool.call(context: tool_context, provider_code: alice.code)
      expect(result.value![:bookings].map { |b| b[:booking_code] }).to include(booking.hashid)
    end

    it "filters by status" do
      booking.status_cancelled!
      result = tool.call(context: tool_context, customer_code: carl.code, status: "cancelled")
      expect(result.value![:bookings].map { |b| b[:booking_code] }).to eq([booking.hashid])
    end

    it "returns a failure when neither code is given" do
      result = tool.call(context: tool_context)
      expect(result).to eq(Failure[:tool_error, "provide at least one of customer_code/provider_code"])
    end

    it "returns a failure for an unrecognized status" do
      result = tool.call(context: tool_context, customer_code: carl.code, status: "bogus")
      expect(result).to eq(Failure[:tool_error, "invalid status 'bogus'"])
    end

    it "returns a failure for an unknown customer_code" do
      result = tool.call(context: tool_context, customer_code: "CZZZZZ")
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'CZZZZZ'"])
    end

    it "returns a failure instead of raising for a malformed (unhashable) customer_code" do
      result = tool.call(context: tool_context, customer_code: "Cnor9")
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'Cnor9'"])
    end

    it "returns a failure when the customer has no bookings" do
      other  = create(:customer_record)
      result = tool.call(context: tool_context, customer_code: other.code)
      expect(result).to eq(Failure[:tool_error, "no bookings found"])
    end

    it "reports the true total even when it exceeds the capped list" do
      # Distinct days, none equal to `monday` (same-day double-booking for one
      # customer is rejected by Calendar::Event#verify_customer_uniqueness),
      # all within Calendar::Event's default 2-week booking horizon
      # (FeatureFlags#max_future_date) regardless of which weekday the suite
      # runs on — `monday` itself can already be up to 7 days out.
      monday_offset = (monday - Date.current).to_i
      day_offsets   = (1..12).to_a - [monday_offset]
      day_offsets.first(11).each do |offset|
        booking_date = Date.current + offset.days
        Calendar::Event.book!(customer: carl, provider: alice, starts_at: booking_date.in_time_zone.change(hour: 10))
      end

      result = tool.call(context: tool_context, customer_code: carl.code)
      expect(result.value![:total]).to eq(12)
      expect(result.value![:bookings].size).to eq(10)
    end
  end
end
