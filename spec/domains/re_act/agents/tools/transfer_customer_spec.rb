# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::TransferCustomer do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "session", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable (auto-runs, matches v2 trusted? true)" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Walkin") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:bruno) { create(:provider_profile, name: "Bruno Diaz") }
    let!(:event) { Calendar::Event.enqueue!(customer: carl, provider: alice) }

    it "moves the customer's oldest queued session to the new provider" do
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: bruno.code)

      expect(result).to be_success
      expect(event.reload.owner).to eq(bruno)
    end

    it "moves to the generic line when provider_code is \"generic\"" do
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: "generic")

      expect(result).to be_success
      expect(event.reload.owner).to eq(Organization.current)
    end

    it "transfers the session matching an explicit session_code" do
      result = tool.call(
        context: tool_context, customer_code: carl.code, provider_code: bruno.code, session_code: event.hashid
      )

      expect(result.success[:session_code]).to eq(event.hashid)
      expect(event.reload.owner).to eq(bruno)
    end

    it "broadcasts the customer, session, and both providers" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_session)
      allow(tool).to receive(:broadcast_provider)

      tool.call(context: tool_context, customer_code: carl.code, provider_code: bruno.code)

      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_session)
      expect(tool).to have_received(:broadcast_provider).with(alice)
      expect(tool).to have_received(:broadcast_provider).with(bruno)
    end

    it "returns a failure for an unknown customer_code" do
      result = tool.call(context: tool_context, customer_code: "CZZZZZ", provider_code: bruno.code)
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'CZZZZZ'"])
    end

    it "returns a failure instead of raising for a malformed (unhashable) customer_code" do
      result = tool.call(context: tool_context, customer_code: "Cnor9", provider_code: bruno.code)
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'Cnor9'"])
    end

    it "returns a failure when the customer is not queued" do
      event.status_cancelled!
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: bruno.code)
      expect(result).to eq(Failure[:tool_error, "customer '#{carl.code}' is not queued"])
    end

    it "returns a failure for an unknown provider_code" do
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: "PZZZZZ")
      expect(result).to eq(Failure[:tool_error, "no provider found for code 'PZZZZZ'"])
    end

    it "returns a failure when the new provider is unavailable today" do
      Calendar::Schedule.mark_unavailable!(provider: bruno, reason: :sick)
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: bruno.code)
      expect(result).to eq(Failure[:tool_error, "provider '#{bruno.code}' is unavailable today"])
    end

    it "returns a failure (not an exception) when the new provider's slot capacity is full" do
      bruno.working_hours.update_all(slots: 1)
      Calendar::Event.enqueue!(customer: create(:customer_record), provider: bruno)

      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: bruno.code)

      expect(result).to be_failure
      expect(result.failure.last).to match(/blocked/i)
      expect(event.reload.owner).to eq(alice)
    end

    it "returns a failure when the customer is already assigned to that provider" do
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code)
      expect(result).to eq(Failure[:tool_error, "customer is already assigned to that provider"])
    end
  end
end
