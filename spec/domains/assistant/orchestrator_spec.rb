# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Orchestrator, :mistral, :deepseek do
  let(:chat) { create(:assistant_chat) }

  describe ".call — short-circuit: negative + pending" do
    it "broadcasts cancelled and clears pending when message is bare 'no'" do
      Assistant::SessionStore.set_pending(chat, summary: "Create John", category: "customer_ops")

      expect { described_class.call(chat: chat, message: "no") }
        .to change { chat.reload.assistant_messages.where(role: "assistant").count }.by(1)

      expect(chat.assistant_messages.where(role: "assistant").last.content).to match(/cancelled/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe ".call — short-circuit: out_of_scope (no DeepSeek call)" do
    it "broadcasts the fixed refusal text when classifier returns :out_of_scope",
      vcr: {cassette_name: "assistant/orchestrator/out_of_scope_delete"} do
      described_class.call(chat: chat, message: "delete customer John")
      expect(chat.assistant_messages.where(role: "assistant").last.content).to match(/can't help/i)
    end
  end

  describe ".call — confirm flow (full two-turn)" do
    it "asks for confirm on first turn, creates customer on second turn",
      vcr: {
        cassette_name: "assistant/orchestrator/create_customer_confirm_flow",
        # Tool results echo back generated codes/IDs; match on method+uri to keep replay stable.
        match_requests_on: %i[method uri]
      } do
      expect do
        described_class.call(chat: chat, message: "add Jane Doe with phone +639171234567")
      end.not_to change(Customer::Record, :count)

      expect(chat.assistant_messages.where(role: "assistant").last.content).to match(/confirm/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      expect do
        described_class.call(chat: chat, message: "yes")
      end.to change(Customer::Record, :count).by(1)

      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end
end
