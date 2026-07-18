# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::BookAppointment do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "booking", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable (auto-runs, matches v3 trusted? true)" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }
    let(:starts_at) { monday.in_time_zone.change(hour: 10) }

    before { create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1) }

    it "creates a tentative Calendar::Event and returns its details" do
      expect do
        result = tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601)
        expect(result.value![:customer_code]).to eq(carl.code)
        expect(result.value![:provider_code]).to eq(alice.code)
        expect(result.value![:ends_at]).to eq((starts_at + 1.hour).iso8601)
        expect(result.value![:summary]).to match(/Carl Booking/).and match(/Alice Cruz/)
      end.to change(Calendar::Event, :count).by(1)

      created = Calendar::Event.order(:created_at).last
      expect(created).to be_status_tentative
    end

    it "accepts duration_minutes" do
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601, duration_minutes: 30)
      expect(result.value![:ends_at]).to eq((starts_at + 30.minutes).iso8601)
    end

    it "broadcasts the customer and provider" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_provider)
      tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601)
      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_provider).with(alice)
    end

    it "broadcasts the booking" do
      allow(tool).to receive(:broadcast_booking)
      tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601)
      expect(tool).to have_received(:broadcast_booking).with(an_instance_of(Calendar::Event))
    end

    it "returns a failure for an unknown customer_code" do
      result = tool.call(context: tool_context, customer_code: "CZZZZZ", provider_code: alice.code, starts_at: starts_at.iso8601)
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'CZZZZZ'"])
    end

    it "returns a failure instead of raising for a malformed (unhashable) customer_code" do
      result = tool.call(context: tool_context, customer_code: "Cnor9", provider_code: alice.code, starts_at: starts_at.iso8601)
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'Cnor9'"])
    end

    it "returns a failure for an unknown provider_code" do
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: "PZZZZZ", starts_at: starts_at.iso8601)
      expect(result).to eq(Failure[:tool_error, "no provider found for code 'PZZZZZ'"])
    end

    it "returns a failure for an unparseable starts_at" do
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code, starts_at: "not a date")
      expect(result).to eq(Failure[:tool_error, "'not a date' is not a valid ISO8601 date-time"])
    end

    it "returns a failure when the slot is at capacity" do
      tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601)
      other = create(:customer_record, name: "Dee Other")

      result = tool.call(context: tool_context, customer_code: other.code, provider_code: alice.code, starts_at: starts_at.iso8601)
      expect(result.failure?).to be(true)
      expect(result.failure[0]).to eq(:tool_error)
      expect(result.failure[1]).to be_present
    end
  end
end
