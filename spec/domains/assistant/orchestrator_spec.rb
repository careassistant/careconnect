# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Orchestrator do
  let(:chat) { create(:assistant_chat) }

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
