# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::Broadcaster do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat)     { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }

  describe ".assistant" do
    it "creates an assistant Message with the given content" do
      expect {
        described_class.assistant(chat, "Hello, customer.")
      }.to change(chat.assistant_messages, :count).by(1)

      msg = chat.assistant_messages.last
      expect(msg.role.to_s).to eq("assistant")
      expect(msg.content).to eq("Hello, customer.")
    end

    it "returns the created message" do
      msg = described_class.assistant(chat, "Hi")
      expect(msg).to be_persisted
      expect(msg).to be_a(Assistant::Message)
    end
  end
end
