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

  describe "#route — single intent with empty TASK_MAP" do
    before do
      allow(Assistant::AI::IntentClassifier).to receive(:classify)
        .and_return(intent: :walk_in_session)
    end

    it "falls back to OutOfScope (no agent registered yet)" do
      expect(Assistant::AI::Broadcaster).to receive(:assistant)
        .with(chat, Assistant::AI::OutOfScope.respond("anything"))
      described_class.new(chat).route("start a haircut session for Juan to John")
    end
  end

  describe "TASK_MAP" do
    it "is empty initially (agents wired in their own tasks)" do
      expect(described_class::TASK_MAP).to eq({})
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
