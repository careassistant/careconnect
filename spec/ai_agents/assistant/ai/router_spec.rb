# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::Router do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat)     { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }

  describe "#route — out of scope" do
    before do
      allow(Assistant::AI::IntentClassifier).to receive(:classify).and_return(intent: :out_of_scope)
    end

    it "broadcasts the OutOfScope reply" do
      expect(Assistant::AI::Broadcaster).to receive(:assistant)
        .with(chat, Assistant::AI::OutOfScope.respond("delete everything"))
      described_class.new(chat).route("delete everything")
    end

    it "does not write active_agent" do
      allow(Assistant::AI::Broadcaster).to receive(:assistant)
      described_class.new(chat).route("delete everything")
      expect(chat.reload.ai_session).to eq({})
    end
  end

  describe "#route — multi intent (Planner not yet wired)" do
    before do
      allow(Assistant::AI::IntentClassifier).to receive(:classify)
        .and_return(intent: :multi, intents: [:walk_in_session, :issue_invoice])
    end

    it "broadcasts a 'not yet supported' reply" do
      expect(Assistant::AI::Broadcaster).to receive(:assistant)
        .with(chat, /not.+supported|one at a time/i)
      described_class.new(chat).route("queue Juan and start Maria's session")
    end
  end

  describe "#route — single intent with unregistered intent" do
    before do
      allow(Assistant::AI::IntentClassifier).to receive(:classify)
        .and_return(intent: :unknown_intent)
    end

    it "falls back to OutOfScope (no agent registered for intent)" do
      expect(Assistant::AI::Broadcaster).to receive(:assistant)
        .with(chat, Assistant::AI::OutOfScope.respond("anything"))
      described_class.new(chat).route("start a haircut session for Juan to John")
    end
  end

  describe "TASK_MAP" do
    it "contains the wired single-intent agents" do
      expect(described_class::TASK_MAP).to include(
        add_order:       Assistant::AI::Agents::AddOrderAgent,
        create_customer: Assistant::AI::Agents::CreateCustomerAgent,
        find_customer:   Assistant::AI::Agents::FindCustomerAgent,
        finish_session:  Assistant::AI::Agents::FinishSessionAgent,
        issue_invoice:   Assistant::AI::Agents::IssueInvoiceAgent,
        queue_customer:  Assistant::AI::Agents::QueueCustomerAgent,
        remove_order:    Assistant::AI::Agents::RemoveOrderAgent,
        update_customer: Assistant::AI::Agents::UpdateCustomerAgent,
        walk_in_session: Assistant::AI::Agents::WalkInSessionAgent
      )
    end
  end

  describe "#route — walk_in_session wired" do
    let!(:provider) { create(:provider_profile, name: "John Santos") }
    let!(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
    let!(:customer) { create(:customer_record, name: "Juan Dela Cruz") }

    before do
      allow(Assistant::AI::IntentClassifier).to receive(:classify).and_return(intent: :walk_in_session)
      allow(Assistant::AI::FieldExtractor).to receive(:extract_session_fields)
        .and_return(customer_name: "Juan", service_names: ["haircut"], provider_name: "John")
    end

    it "broadcasts the confirmation prompt and saves active_agent" do
      described_class.new(chat).route("start a haircut session for Juan to John")

      msg = chat.reload.assistant_messages.last
      expect(msg.content).to match(/reply yes/i)
      expect(chat.ai_session["active_agent"]).to eq("walk_in_session")
      expect(chat.ai_session["agent_state"]["state"]).to eq("confirming")
    end

    it "executes ToolExecutor on yes confirmation" do
      described_class.new(chat).route("start a haircut session for Juan to John")
      expect {
        described_class.new(chat.reload).route("yes")
      }.to change(Commerce::Order, :count).by(1)

      expect(chat.reload.ai_session).to eq({})
    end
  end

  describe "#route — NeedsClarification raised from #advance" do
    let(:agent_class) do
      Class.new(Assistant::BaseAgent) do
        def advance(_msg)
          raise Assistant::NeedsClarification.new(
            reply:       "Which Juan?",
            agent_state: { state: :resolving, candidates: %w[C-JDC C-JR2] }
          )
        end
      end
    end

    before do
      stub_const("Assistant::AI::Router::TASK_MAP", { create_customer: agent_class }.freeze)
      allow(Assistant::AI::IntentClassifier).to receive(:classify).and_return(intent: :create_customer)
    end

    it "saves active_agent + agent_state and broadcasts the clarification reply" do
      expect(Assistant::AI::Broadcaster).to receive(:assistant).with(chat, "Which Juan?")
      described_class.new(chat).route("create a customer named Juan")
      expect(chat.reload.ai_session["active_agent"]).to eq("create_customer")
      expect(chat.ai_session["agent_state"]).to include("state" => "resolving")
    end
  end
end
