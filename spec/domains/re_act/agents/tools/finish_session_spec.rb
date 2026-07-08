# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::FinishSession do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:account) { create(:account) }
  let(:chat) { instance_double(ReAct::Chat, account: account) }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat:, user: nil, agent_name: "session", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is confirmable (gated, matches v2 cashier_required?/trusted? false)" do
    expect(tool.confirmable?).to be(true)
  end

  describe "#allowed?" do
    it "is true with an open cashier for the chat's account" do
      create(:commerce_cashier, account:)
      expect(tool.allowed?(tool_context)).to be(true)
    end

    it "is false without an open cashier" do
      expect(tool.allowed?(tool_context)).to be(false)
    end
  end

  describe "#preflight" do
    let!(:carl) { create(:customer_record, name: "Carl Walkin") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:event) { Calendar::Event.enqueue!(customer: carl, provider: alice).tap(&:status_in_session!) }
    let(:good_preflight_args) { {"session_code" => event.hashid} }
    let(:bad_preflight_args) { {"session_code" => "QZZZZZ"} }

    it_behaves_like "a preflighted confirmable tool"

    it "rejects a session that is not in session" do
      event.status_upcoming!
      expect(tool.preflight(good_preflight_args)).to match(/not in session/)
    end
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Walkin") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:massage) { create(:catalog_service, name: "Massage") }
    let!(:queued) { Calendar::Event.enqueue!(customer: carl, provider: alice) }

    let!(:started_session) do
      ReAct::Tools::StartQueuedSession.new.call(
        context: tool_context, session_code: queued.hashid, service_codes: [massage.code]
      )
      queued.reload
    end

    it "finishes the session and closes its order" do
      result = tool.call(context: tool_context, session_code: started_session.hashid)

      expect(result).to be_success
      expect(started_session.reload).to be_status_occured
      order = Commerce::Order.find_by!(created_by: started_session)
      expect(result.success[:order_code]).to eq(order.hashid)
      expect(result.success[:total_cents]).to eq(order.total_cents)
    end

    it "broadcasts the customer, session, provider, and order" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_session)
      allow(tool).to receive(:broadcast_provider)
      allow(tool).to receive(:broadcast_order)

      tool.call(context: tool_context, session_code: started_session.hashid)

      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_session)
      expect(tool).to have_received(:broadcast_provider).with(alice)
      expect(tool).to have_received(:broadcast_order)
    end

    it "returns a failure for an unknown session_code" do
      result = tool.call(context: tool_context, session_code: "QZZZZZ")
      expect(result).to eq(Failure[:tool_error, "no session found for code 'QZZZZZ'"])
    end

    it "returns a failure when the session is not in_session" do
      other  = Calendar::Event.enqueue!(customer: create(:customer_record), provider: Organization.current)
      result = tool.call(context: tool_context, session_code: other.hashid)
      expect(result).to eq(Failure[:tool_error, "session '#{other.hashid}' is upcoming, not in session"])
    end

    describe "#confirmation_message" do
      it "names the customer when the session resolves" do
        message = tool.confirmation_message({"session_code" => started_session.hashid})
        expect(message).to eq("Finish Carl Walkin's session — confirm?")
      end

      it "falls back to the port default for an unresolvable session_code" do
        expect(tool.confirmation_message({"session_code" => "QZZZZZ"}))
          .to eq("Finish session (session code: QZZZZZ) — confirm?")
      end
    end
  end
end
