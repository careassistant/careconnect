# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::RescheduleBooking do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is confirmable (gated, matches v3 trusted? false)" do
    expect(tool.confirmable?).to be(true)
  end

  describe "#preflight" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:booking) do
      Calendar::Event.book!(
        customer: carl,
        provider: alice,
        starts_at: Date.current.next_occurring(:monday).in_time_zone.change(hour: 10)
      )
    end
    let(:new_time) { Date.current.next_occurring(:monday).in_time_zone.change(hour: 14) }
    let(:good_preflight_args) { {"booking_code" => booking.hashid, "starts_at" => new_time.iso8601} }
    let(:bad_preflight_args) { {"booking_code" => "QZZZZZ", "starts_at" => new_time.iso8601} }

    it_behaves_like "a preflighted confirmable tool"

    it "rejects an unparseable starts_at" do
      expect(tool.preflight("booking_code" => booking.hashid, "starts_at" => "not a date"))
        .to match(/not a valid ISO8601/)
    end
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }
    let(:new_time) { monday.in_time_zone.change(hour: 14) }

    before { create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1) }

    let!(:booking) { Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10)) }

    it "moves the booking, keeping its original duration" do
      original_starts_at = monday.in_time_zone.change(hour: 9)

      other = Calendar::Event.book!(
        customer: create(:customer_record),
        provider: alice,
        starts_at: original_starts_at,
        ends_at: original_starts_at + 45.minutes
      )

      tool.call(context: tool_context, booking_code: other.hashid, starts_at: new_time.iso8601)

      other.reload
      expect(other.starts_at).to eq(new_time)
      expect(other.ends_at).to eq(new_time + 45.minutes)
    end

    it "accepts a new duration_minutes" do
      tool.call(context: tool_context, booking_code: booking.hashid, starts_at: new_time.iso8601, duration_minutes: 30)
      expect(booking.reload.ends_at).to eq(new_time + 30.minutes)
    end

    it "broadcasts the customer, provider owner, and booking" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_provider)
      allow(tool).to receive(:broadcast_booking)
      tool.call(context: tool_context, booking_code: booking.hashid, starts_at: new_time.iso8601)
      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_provider).with(alice)
      expect(tool).to have_received(:broadcast_booking).with(booking)
    end

    it "returns a failure for an unknown booking_code" do
      result = tool.call(context: tool_context, booking_code: "QZZZZZ", starts_at: new_time.iso8601)
      expect(result).to eq(Failure[:tool_error, "no booking found for code 'QZZZZZ'"])
    end

    it "returns a failure for a non-tentative booking" do
      booking.status_cancelled!
      result = tool.call(context: tool_context, booking_code: booking.hashid, starts_at: new_time.iso8601)
      expect(result).to eq(Failure[:tool_error, "booking '#{booking.hashid}' is cancelled, not reschedulable"])
    end

    it "returns a failure for an unparseable starts_at" do
      result = tool.call(context: tool_context, booking_code: booking.hashid, starts_at: "not a date")
      expect(result).to eq(Failure[:tool_error, "'not a date' is not a valid ISO8601 date-time"])
    end
  end
end
