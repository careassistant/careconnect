# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::CancelQueuedCustomer do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "session", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is confirmable (gated, matches v2 trusted? false)" do
    expect(tool.confirmable?).to be(true)
  end

  describe "#preflight" do
    let!(:carl) { create(:customer_record, name: "Carl Walkin") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:event) { Calendar::Event.enqueue!(customer: carl, provider: alice) }
    let(:good_preflight_args) { {"customer_code" => carl.code} }
    let(:bad_preflight_args) { {"customer_code" => "CZZZZZ"} }

    it_behaves_like "a preflighted confirmable tool"

    it "rejects a customer with no queued session" do
      event.status_cancelled!
      expect(tool.preflight(good_preflight_args)).to match(/no queued session/)
    end
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Walkin") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:event) { Calendar::Event.enqueue!(customer: carl, provider: alice) }

    it "cancels the customer's oldest queued session when no session_code is given" do
      result = tool.call(context: tool_context, customer_code: carl.code)

      expect(result).to be_success
      expect(event.reload).to be_status_cancelled
    end

    it "cancels the queued session matching an explicitly given session_code" do
      result = tool.call(context: tool_context, customer_code: carl.code, session_code: event.hashid)

      expect(result.success[:session_code]).to eq(event.hashid)
      expect(event.reload).to be_status_cancelled
    end

    it "broadcasts the customer, session, and provider" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_session)
      allow(tool).to receive(:broadcast_provider)

      tool.call(context: tool_context, customer_code: carl.code)

      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_session)
      expect(tool).to have_received(:broadcast_provider).with(alice)
    end

    it "returns a failure for an unknown customer_code" do
      result = tool.call(context: tool_context, customer_code: "CZZZZZ")
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'CZZZZZ'"])
    end

    it "returns a failure instead of raising for a malformed (unhashable) customer_code" do
      result = tool.call(context: tool_context, customer_code: "Cnor9")
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'Cnor9'"])
    end

    it "returns a failure when the customer has no queued session" do
      event.status_cancelled!
      result = tool.call(context: tool_context, customer_code: carl.code)
      expect(result).to eq(Failure[:tool_error, "no queued session found for customer '#{carl.code}'"])
    end

    it "returns a failure when session_code belongs to a different customer" do
      other_customer = create(:customer_record)
      other_event    = Calendar::Event.enqueue!(customer: other_customer, provider: alice)

      result = tool.call(context: tool_context, customer_code: carl.code, session_code: other_event.hashid)
      expect(result).to eq(Failure[:tool_error, "no queued session found for customer '#{carl.code}'"])
    end
  end
end
