# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::FindActiveSession do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "session", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable (read-only)" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Walkin") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:massage) { create(:catalog_service, name: "Massage") }
    let!(:queued) { Calendar::Event.enqueue!(customer: carl, provider: alice) }
    let(:account) { create(:account) }
    let(:chat) { instance_double(ReAct::Chat, account: account) }
    let(:start_context) { ReAct::Domain::Ports::ToolContext.new(chat:, user: nil, agent_name: "session", depth: 1) }

    before do
      ReAct::Tools::StartQueuedSession.new.call(
        context: start_context, session_code: queued.hashid, service_codes: [massage.code]
      )
    end

    it "returns the customer's in-progress session details, including the order_code" do
      order  = Commerce::Order.find_by!(created_by: queued)
      result = tool.call(context: tool_context, customer_code: carl.code)

      expect(result).to be_success
      expect(result.success[:session_code]).to eq(queued.reload.hashid)
      expect(result.success[:order_code]).to eq(order.hashid)
      expect(result.success[:provider_code]).to eq(alice.code)
      expect(result.success[:provider_name]).to eq(alice.full_name)
      expect(result.success[:service_names]).to eq(["Massage"])
    end

    it "returns a failure for an unknown customer_code" do
      result = tool.call(context: tool_context, customer_code: "CZZZZZ")
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'CZZZZZ'"])
    end

    it "returns a failure instead of raising for a malformed (unhashable) customer_code" do
      result = tool.call(context: tool_context, customer_code: "Cnor9")
      expect(result).to eq(Failure[:tool_error, "no customer found for code 'Cnor9'"])
    end

    it "returns a failure when the customer has no active session" do
      other  = create(:customer_record)
      result = tool.call(context: tool_context, customer_code: other.code)
      expect(result).to eq(Failure[:tool_error, "no active session for customer '#{other.code}'"])
    end
  end
end
