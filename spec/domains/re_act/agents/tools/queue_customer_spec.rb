# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::QueueCustomer do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "session", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable (additive, matches v2 trusted? true)" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Walkin") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }

    it "queues the customer under the generic (organization) line when no provider_code is given" do
      result = tool.call(context: tool_context, customer_code: carl.code)

      expect(result).to be_success
      event = Calendar::Event.status_upcoming.find_by(customer: carl)
      expect(event.owner).to eq(Organization.current)
      expect(result.success[:queue_position]).to eq(1)
      expect(result.success[:provider_code]).to be_nil
    end

    it "queues the customer under a named provider's line" do
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code)

      expect(result).to be_success
      event = Calendar::Event.status_upcoming.find_by(customer: carl)
      expect(event.owner).to eq(alice)
      expect(result.success[:provider_code]).to eq(alice.code)
    end

    it "broadcasts the customer and session, plus the provider when named" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_session)
      allow(tool).to receive(:broadcast_provider)

      tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code)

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

    it "returns a failure for an unknown provider_code" do
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: "PZZZZZ")
      expect(result).to eq(Failure[:tool_error, "no provider found for code 'PZZZZZ'"])
    end

    it "returns a failure when already queued for that owner" do
      tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code)
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code)

      expect(result).to be_failure
      expect(result.failure[1]).to include("already queued")
    end

    it "returns a failure when the named provider is unavailable today" do
      allow_any_instance_of(Provider::Profile).to receive(:unavailable_on?).and_return(true)
      result = tool.call(context: tool_context, customer_code: carl.code, provider_code: alice.code)

      expect(result).to eq(Failure[:tool_error, "provider '#{alice.code}' is unavailable today"])
    end
  end
end
