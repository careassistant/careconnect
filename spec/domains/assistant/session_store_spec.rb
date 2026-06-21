# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::SessionStore do
  let(:chat) { create(:assistant_chat) }

  describe ".pending?" do
    it "is false when ai_session has no awaiting key" do
      expect(described_class.pending?(chat)).to be false
    end

    it "is true when ai_session has an awaiting value" do
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => "confirmation"})
      expect(described_class.pending?(chat)).to be true
    end

    it "is false when awaiting is blank" do
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => ""})
      expect(described_class.pending?(chat)).to be false
    end
  end

  describe ".clear" do
    it "resets ai_session to an empty hash" do
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => "confirmation"})
      described_class.clear(chat)
      expect(chat.reload.ai_session).to eq({})
      expect(described_class.pending?(chat.reload)).to be false
    end

    it "is a no-op when ai_session is already empty" do
      expect { described_class.clear(chat) }.not_to raise_error
      expect(described_class.pending?(chat.reload)).to be false
    end
  end
end
