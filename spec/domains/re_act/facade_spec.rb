# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct do
  include Dry::Monads[:result]

  let(:account) { create(:account) }

  describe ".spawn" do
    it "creates a pending root chat carrying agent class name, goal, owner, and model" do
      chat = described_class.spawn(ReActDemo::DemoAgent, goal: "find the code for Paris", account:)

      expect(chat).to be_a(ReAct::Chat)
      expect(chat).to be_persisted
      expect(chat.agent).to eq("ReActDemo::DemoAgent")
      expect(chat.goal).to eq("find the code for Paris")
      expect(chat.account).to eq(account)
      expect(chat.status).to eq("pending")
      expect(chat.depth).to eq(0)
      expect(chat.ai_model.model_id).to eq("mistral-small-latest")
    end
  end

  describe ".run" do
    let(:chat) { described_class.spawn(ReActDemo::DemoAgent, goal: "g", account:) }

    it "returns the envelope hash from a RunAgent result" do
      outcome   = Success(ReAct::Domain::RunOutcome::Completed.new(chat_id: chat.id))
      run_agent = instance_double(ReAct::Application::RunAgent, call: outcome)
      allow(ReAct::Application::RunAgent).to receive(:new).and_return(run_agent)
      chat.messages.create!(role: "assistant", content: "The code is ZX-99.")

      envelope = described_class.run(chat:, run_at: 1.0)

      expect(run_agent).to have_received(:call).with(chat:, run_at: 1.0, decision: nil)
      expect(envelope).to include(status: :completed, message: "The code is ZX-99.", chat_id: chat.id)
    end

    it "refuses a closed chat with the :closed envelope and no state writes" do
      chat.update!(status: :closed)
      envelope = described_class.run(chat:, run_at: 1.0)
      expect(envelope[:status]).to eq(:closed)
      expect(chat.reload.status).to eq("closed")
    end
  end
end
