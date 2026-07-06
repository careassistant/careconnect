# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::CancelBooking do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is confirmable (gated, matches v3 trusted? false)" do
    expect(tool.confirmable?).to be(true)
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }
    let!(:booking) { Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday.in_time_zone.change(hour: 10)) }

    it "cancels a tentative booking and returns its details" do
      result = tool.call(context: tool_context, booking_code: booking.hashid)
      expect(booking.reload).to be_status_cancelled
      expect(result.value![:booking_code]).to eq(booking.hashid)
      expect(result.value![:customer_code]).to eq(carl.code)
      expect(result.value![:summary]).to match(/Carl Booking/)
    end

    it "broadcasts the customer and provider owner" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_provider)
      tool.call(context: tool_context, booking_code: booking.hashid)
      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_provider).with(alice)
    end

    it "returns a failure for an unknown booking_code" do
      result = tool.call(context: tool_context, booking_code: "QZZZZZ")
      expect(result).to eq(Failure[:tool_error, "no booking found for code 'QZZZZZ'"])
    end

    it "returns a failure for a non-tentative booking" do
      booking.status_cancelled!
      result = tool.call(context: tool_context, booking_code: booking.hashid)
      expect(result).to eq(Failure[:tool_error, "booking '#{booking.hashid}' is cancelled, not cancellable"])
    end
  end
end
