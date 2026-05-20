# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::SessionStore do
  let(:chat) { create(:assistant_chat) }

  describe ".pending?" do
    it "is false when ai_session is empty" do
      chat.update!(ai_session: {})
      expect(described_class.pending?(chat)).to be false
    end

    it "is true when pending_action is set" do
      chat.update!(ai_session: {"pending_action" => {"summary" => "..."}})
      expect(described_class.pending?(chat)).to be true
    end
  end

  describe ".set_pending" do
    it "writes summary, category, and set_at to ai_session" do
      freeze_time = Time.utc(2026, 5, 20, 14, 23, 0)
      travel_to(freeze_time) do
        described_class.set_pending(chat, summary: "Create John", category: "customer_ops")
      end

      payload = chat.reload.ai_session["pending_action"]
      expect(payload["summary"]).to eq("Create John")
      expect(payload["category"]).to eq("customer_ops")
      expect(payload["set_at"]).to eq(freeze_time.iso8601)
    end

    it "truncates very long summaries to 200 chars" do
      long_text = "x" * 500
      described_class.set_pending(chat, summary: long_text, category: "customer_ops")
      expect(chat.reload.ai_session.dig("pending_action", "summary").length).to eq(200)
    end

    it "overwrites any prior pending_action" do
      chat.update!(ai_session: {"pending_action" => {"summary" => "old"}})
      described_class.set_pending(chat, summary: "new", category: "customer_ops")
      expect(chat.reload.ai_session.dig("pending_action", "summary")).to eq("new")
    end
  end

  describe ".clear_pending" do
    it "removes pending_action from ai_session" do
      chat.update!(ai_session: {"pending_action" => {"summary" => "..."}})
      described_class.clear_pending(chat)
      expect(chat.reload.ai_session).not_to have_key("pending_action")
    end

    it "is a no-op when there's no pending" do
      chat.update!(ai_session: {})
      expect { described_class.clear_pending(chat) }.not_to change { chat.reload.ai_session }
    end

    it "preserves other ai_session keys" do
      chat.update!(ai_session: {"pending_action" => {"summary" => "..."}, "other_key" => "kept"})
      described_class.clear_pending(chat)
      expect(chat.reload.ai_session).to eq({"other_key" => "kept"})
    end
  end
end
