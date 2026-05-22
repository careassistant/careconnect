# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::SessionStore do
  let(:chat) { create(:assistant_chat) }

  describe ".pending?" do
    it "is false when no open dispatch children exist" do
      expect(described_class.pending?(chat)).to be false
    end

    it "is true when an open dispatch child chat exists" do
      chat.children.create!(
        agent: Assistant::DispatchAgent.name,
        status: :open,
        assistant_ai_model: chat.assistant_ai_model
      )
      expect(described_class.pending?(chat)).to be true
    end

    it "is false when the dispatch child is closed" do
      chat.children.create!(
        agent: Assistant::DispatchAgent.name,
        status: :closed,
        assistant_ai_model: chat.assistant_ai_model
      )
      expect(described_class.pending?(chat)).to be false
    end
  end

  describe ".set_pending" do
    it "is a no-op (legacy stub — pending state lives in dispatch children)" do
      expect { described_class.set_pending(chat, summary: "anything", category: "customer_ops") }
        .not_to raise_error
    end
  end

  describe ".clear_pending" do
    it "closes all open dispatch children" do
      child = chat.children.create!(
        agent: Assistant::DispatchAgent.name,
        status: :open,
        assistant_ai_model: chat.assistant_ai_model
      )
      described_class.clear_pending(chat)
      expect(child.reload.status).to eq("closed")
      expect(described_class.pending?(chat.reload)).to be false
    end

    it "is a no-op when there are no open dispatch children" do
      expect { described_class.clear_pending(chat) }.not_to raise_error
      expect(described_class.pending?(chat)).to be false
    end

    it "only closes dispatch children, not other children" do
      dispatch_child = chat.children.create!(
        agent: Assistant::DispatchAgent.name,
        status: :open,
        assistant_ai_model: chat.assistant_ai_model
      )
      actor_child    = chat.children.create!(
        agent: Assistant::ActorAgent.name,
        status: :open,
        assistant_ai_model: chat.assistant_ai_model
      )
      described_class.clear_pending(chat)
      expect(dispatch_child.reload.status).to eq("closed")
      expect(actor_child.reload.status).to eq("open")
    end
  end
end
