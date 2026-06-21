# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Orchestrator do
  let(:chat) { create(:assistant_chat) }

  describe ".call — unfulfilled dispatch" do
    it "clears the dispatch ai_session and emits a :done reply without closing the dispatch" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:customer_ops)
      allow_any_instance_of(described_class).to receive(:interrupt_on_updated_instructions!)

      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)
      dispatch.update!(ai_session: { "category" => "customer_ops", "intent" => "create" })

      unfulfilled_resp = double("response", content: {
        "status"               => "unfulfilled",
        "confirmation_message" => "I couldn't figure that out — could you rephrase?"
      })
      allow(dispatch).to receive(:ask).and_return(unfulfilled_resp)
      allow(Assistant::DispatchAgent).to receive(:find).and_return(dispatch)

      described_class.new(chat: chat).call(message: "do something unclear")

      expect(dispatch.reload.ai_session).to eq({})

      payload = JSON.parse(chat.reload.messages.where(role: "assistant").last.content)
      expect(payload["status"]).to eq("done")
      expect(payload["message"]).to eq("I couldn't figure that out — could you rephrase?")

      expect(dispatch.reload.status_open?).to be true
    end
  end

  describe ".call — read lane routing" do
    it "routes an :analytics message to the DeskAgent read lane" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)
      desk = instance_double(Assistant::DeskAgent, ask: double(content: "Revenue today: ₱0.00"))
      allow_any_instance_of(described_class).to receive(:resolve_desk_chat).and_return(desk)

      described_class.new(chat: chat).call(message: "revenue this week")

      expect(desk).to have_received(:ask).with("revenue this week")
    end
  end

  describe ".call — short-circuit: negative + pending" do
    it "broadcasts cancelled and clears pending when message is bare 'no'" do
      # Seed an open dispatch child to simulate a pending confirmation
      chat.children.create!(
        agent: Assistant::DispatchAgent.name,
        status: :open,
        ai_model: chat.ai_model
      )

      expect { described_class.new(chat: chat).call(message: "no") }
        .to change { chat.reload.messages.where(role: "assistant").count }.by(1)

      expect(chat.messages.where(role: "assistant").last.content).to match(/cancelled/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end
end
