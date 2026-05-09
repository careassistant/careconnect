# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::SessionStore do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat)     { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }

  describe ".load" do
    it "returns an empty hash for a fresh chat" do
      expect(described_class.load(chat)).to eq({})
    end

    it "returns symbolized keys at every depth" do
      chat.update!(ai_session: {
        "active_agent" => "walk_in_session",
        "agent_state"  => { "state" => "confirming", "customer" => { "id" => 17 } }
      })
      loaded = described_class.load(chat)
      expect(loaded[:active_agent]).to eq("walk_in_session")
      expect(loaded[:agent_state][:state]).to eq("confirming")
      expect(loaded[:agent_state][:customer][:id]).to eq(17)
    end
  end

  describe ".save" do
    it "merges into existing ai_session" do
      chat.update!(ai_session: { "existing" => "value" })
      described_class.save(chat, active_agent: :walk_in_session, agent_state: { foo: 1 })
      chat.reload
      expect(chat.ai_session["existing"]).to eq("value")
      expect(chat.ai_session["active_agent"]).to eq("walk_in_session")
      expect(chat.ai_session["agent_state"]).to eq("foo" => 1)
    end

    it "overwrites top-level keys (no deep merge)" do
      chat.update!(ai_session: { "agent_state" => { "foo" => 1, "bar" => 2 } })
      described_class.save(chat, agent_state: { baz: 3 })
      chat.reload
      expect(chat.ai_session["agent_state"]).to eq("baz" => 3)
    end
  end

  describe ".clear!" do
    it "removes :active_agent and its paired :agent_state" do
      chat.update!(ai_session: {
        "active_agent" => "x",
        "agent_state"  => { "y" => 1 },
        "active_plan"  => { "z" => 2 }
      })
      described_class.clear!(chat, :active_agent)
      chat.reload
      expect(chat.ai_session).not_to have_key("active_agent")
      expect(chat.ai_session).not_to have_key("agent_state")
      expect(chat.ai_session["active_plan"]).to eq("z" => 2)
    end

    it "removes :active_plan when given that key" do
      chat.update!(ai_session: { "active_plan" => { "tasks" => [] }, "other" => "keep" })
      described_class.clear!(chat, :active_plan)
      chat.reload
      expect(chat.ai_session).not_to have_key("active_plan")
      expect(chat.ai_session["other"]).to eq("keep")
    end
  end
end
