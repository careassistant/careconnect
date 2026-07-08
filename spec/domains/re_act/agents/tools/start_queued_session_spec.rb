# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::StartQueuedSession do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:account) { create(:account) }
  let(:chat) { instance_double(ReAct::Chat, account: account) }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat:, user: nil, agent_name: "session", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is confirmable (gated, matches v2 cashier_required?/trusted? true)" do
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
    let!(:massage) { create(:catalog_service, name: "Massage") }
    let!(:event) { Calendar::Event.enqueue!(customer: carl, provider: alice) }
    let(:good_preflight_args) { {"session_code" => event.hashid, "service_codes" => [massage.code]} }
    let(:bad_preflight_args) { {"session_code" => "QZZZZZ", "service_codes" => [massage.code]} }

    it_behaves_like "a preflighted confirmable tool"

    it "rejects an unknown service code" do
      expect(tool.preflight("session_code" => event.hashid, "service_codes" => ["SVC-ZZZ"]))
        .to match(/no service found/)
    end

    it "rejects an unknown provider code" do
      args = {"session_code" => event.hashid, "provider_code" => "PZZZZZ", "service_codes" => [massage.code]}
      expect(tool.preflight(args)).to match(/no provider found/)
    end

    it "stays clean when the provider is merely busy — approve-time state, not arg garbage" do
      Calendar::Event.enqueue!(customer: create(:customer_record), provider: alice).status_in_session!
      expect(tool.preflight(good_preflight_args)).to be_nil
    end
  end

  describe "#call" do
    let!(:carl) { create(:customer_record, name: "Carl Walkin") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:massage) { create(:catalog_service, name: "Massage") }
    let!(:event) { Calendar::Event.enqueue!(customer: carl, provider: alice) }

    it "starts the session, opening a draft-turned-in_progress order" do
      result = tool.call(context: tool_context, session_code: event.hashid, service_codes: [massage.code])

      expect(result).to be_success
      expect(event.reload).to be_status_in_session
      order = Commerce::Order.find_by!(created_by: event)
      expect(order).to be_in_progress
      expect(result.success[:order_code]).to eq(order.hashid)
    end

    it "defaults to the event's own owner when provider_code is omitted" do
      result = tool.call(context: tool_context, session_code: event.hashid, service_codes: [massage.code])
      expect(result).to be_success
      expect(event.reload.owner).to eq(alice)
    end

    it "uses an explicitly given provider_code" do
      bob    = create(:provider_profile, name: "Bob Reyes")
      result = tool.call(
        context: tool_context, session_code: event.hashid, service_codes: [massage.code], provider_code: bob.code
      )
      expect(result).to be_success
      expect(event.reload.owner).to eq(bob)
    end

    it "broadcasts the customer, session, provider, and order" do
      allow(tool).to receive(:broadcast_customer)
      allow(tool).to receive(:broadcast_session)
      allow(tool).to receive(:broadcast_provider)
      allow(tool).to receive(:broadcast_order)

      tool.call(context: tool_context, session_code: event.hashid, service_codes: [massage.code])

      expect(tool).to have_received(:broadcast_customer).with(carl)
      expect(tool).to have_received(:broadcast_session)
      expect(tool).to have_received(:broadcast_provider).with(alice)
      expect(tool).to have_received(:broadcast_order)
    end

    it "returns a failure for an unknown session_code" do
      result = tool.call(context: tool_context, session_code: "QZZZZZ", service_codes: [massage.code])
      expect(result).to eq(Failure[:tool_error, "no queued session found for code 'QZZZZZ'"])
    end

    it "returns a failure when the session is not upcoming" do
      event.status_cancelled!
      result = tool.call(context: tool_context, session_code: event.hashid, service_codes: [massage.code])
      expect(result).to eq(Failure[:tool_error, "session '#{event.hashid}' is cancelled, not queued"])
    end

    it "returns a failure for an unknown provider_code" do
      result = tool.call(
        context: tool_context, session_code: event.hashid, service_codes: [massage.code], provider_code: "PZZZZZ"
      )
      expect(result).to eq(Failure[:tool_error, "no provider found for code 'PZZZZZ'"])
    end

    it "returns a failure when the queue entry has no specific provider and none is given" do
      generic_event = Calendar::Event.enqueue!(customer: create(:customer_record), provider: Organization.current)
      result        = tool.call(context: tool_context, session_code: generic_event.hashid, service_codes: [massage.code])
      expect(result).to eq(
        Failure[:tool_error, "no provider_code given and this queue entry has no specific provider"]
      )
    end

    it "returns a failure listing missing service codes" do
      result = tool.call(context: tool_context, session_code: event.hashid, service_codes: [massage.code, "SVC-ZZZ"])
      expect(result).to eq(Failure[:tool_error, "no service found for code(s): SVC-ZZZ"])
    end

    it "returns a failure when the provider is already serving another session" do
      other_customer = create(:customer_record)
      other_event    = Calendar::Event.enqueue!(customer: other_customer, provider: alice)
      tool.call(context: tool_context, session_code: other_event.hashid, service_codes: [massage.code])

      result = tool.call(context: tool_context, session_code: event.hashid, service_codes: [massage.code])
      expect(result).to eq(
        Failure[:tool_error, "provider '#{alice.code}' is already serving session '#{other_event.reload.hashid}'"]
      )
    end

    describe "#confirmation_message" do
      it "names the customer, provider, and services when everything resolves" do
        message = tool.confirmation_message({"session_code" => event.hashid, "service_codes" => [massage.code]})
        expect(message).to eq("Start Carl Walkin's session with Alice Cruz (Massage) — confirm?")
      end

      it "falls back to the port default when the session doesn't resolve" do
        message = tool.confirmation_message({"session_code" => "QZZZZZ", "service_codes" => [massage.code]})
        expect(message).to start_with("Start queued session")
      end
    end
  end
end
