# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Broadcaster do
  let(:chat) { create(:assistant_chat) }

  describe ".push", skip: "not used anywhere" do
    it "appends an assistant message to the chat" do
      expect do
        described_class.push(chat, "Hello from v3")
      end.to change { chat.reload.assistant_messages.count }.by(1)
    end

    it "stores the role as :assistant" do
      described_class.push(chat, "Hello")
      expect(chat.assistant_messages.last.role.to_s).to eq("assistant")
    end

    it "returns the created message" do
      message = described_class.push(chat, "Hello")
      expect(message).to be_a(Assistant::Message)
      expect(message.content).to eq("Hello")
    end
  end
end
