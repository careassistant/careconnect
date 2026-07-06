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

    it "enriches a suspended envelope with the pending chain, tool and args (§7.3)" do
      message   = chat.messages.create!(role: "assistant", content: "calling archive")
      tool_call = message.tool_calls.create!(
        tool_call_id: "tc-1",
        name: "archive_city",
        arguments: {"city" => "Berlin"}
      )
      chat.messages.create!(
        role: "tool",
        content: "awaiting confirmation",
        assistant_tool_call_id: tool_call.id,
        tool_success: nil
      )
      outcome   = Success(
        ReAct::Domain::RunOutcome::Suspended.new(
          chat_id: chat.id, reason: :awaiting_confirmation, pending_chat_id: chat.id
        )
      )
      run_agent = instance_double(ReAct::Application::RunAgent, call: outcome)
      allow(ReAct::Application::RunAgent).to receive(:new).and_return(run_agent)

      envelope = described_class.run(chat:, run_at: 1.0)

      expect(envelope[:chain]).to eq(["demo"])
      expect(envelope[:pending_tool]).to eq("archive_city")
      expect(envelope[:pending_args]).to eq({"city" => "Berlin"})
    end
  end

  describe ".compose (design §5.3)" do
    after do
      ReAct::Agents::Registry.unregister("quick_triage")
      ReAct::Composed.send(:remove_const, :QuickTriage) if ReAct::Composed.const_defined?(:QuickTriage, false)
    end

    def compose_triage
      ReAct.compose(
        name: "quick_triage",
        model: "mistral-small-latest",
        role: "Run a fast city check and summarize.",
        elicitation: ReAct::Elicitation::ZERO_BUDGET,
        agents: %i[demo],
        policy: {max_steps: 4}
      )
    end

    it "defines, names, and registers a real class — resume-safe by construction" do
      klass = compose_triage

      expect(klass.name).to eq("ReAct::Composed::QuickTriage")
      expect(ReAct::Agents::Registry.resolve("quick_triage")).to eq(klass)
      expect(klass.config.tools.sole).to be_a(ReAct::Infrastructure::Tools::AgentTool)
      expect(klass.config.policy.max_steps).to eq(4)
      # The persistence convention holds: constantize round-trips.
      expect(klass.name.constantize.config.name).to eq("quick_triage")
    end

    it "spawns chats whose agent column recovers the composed config" do
      klass = compose_triage
      chat  = ReAct.spawn(klass, goal: "check Berlin", account:)
      expect(chat.agent).to eq("ReAct::Composed::QuickTriage")
      expect(ReAct::Agents::Resolver.new.agent_config_for(chat)).to eq(klass.config)
    end

    it "raises on a duplicate name" do
      compose_triage
      expect { compose_triage }.to raise_error(ReAct::Agents::Registry::DuplicateName)
    end
  end
end
