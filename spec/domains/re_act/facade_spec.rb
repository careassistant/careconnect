# frozen_string_literal: true

require "rails_helper"
require "dry/container/stub"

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

  describe ".find_chat" do
    it "returns the latest engaged root chat for the agent and account" do
      described_class.spawn(ReActDemo::DemoAgent, goal: "older", account:)
      latest = described_class.spawn(ReActDemo::DemoAgent, goal: "newer", account:)

      expect(described_class.find_chat(ReActDemo::DemoAgent, account:)).to eq(latest)
    end

    it "returns nil when the account has no chat for the agent" do
      expect(described_class.find_chat(ReActDemo::DemoAgent, account:)).to be_nil
    end

    it "ignores disengaged chats (closed/failed/error)" do
      chat = described_class.spawn(ReActDemo::DemoAgent, goal: "g", account:)
      chat.update!(status: :closed)

      expect(described_class.find_chat(ReActDemo::DemoAgent, account:)).to be_nil
    end

    it "ignores chats of other agents and other accounts" do
      described_class.spawn(ReActDemo::AskerAgent, goal: "g", account:)
      described_class.spawn(ReActDemo::DemoAgent, goal: "g", account: create(:account))

      expect(described_class.find_chat(ReActDemo::DemoAgent, account:)).to be_nil
    end

    it "ignores sub-chats — only roots are resumable entry points" do
      root      = described_class.spawn(ReActDemo::DemoAgent, goal: "g", account:)
      message   = root.messages.create!(role: "assistant", content: "delegating")
      tool_call = message.tool_calls.create!(tool_call_id: "tc-1", name: "agent__demo", arguments: {})
      ReAct::Chat.create!(
        agent: "ReActDemo::DemoAgent",
        goal: "sub",
        account:,
        depth: 1,
        status: :running,
        parent: root,
        spawning_tool_call: tool_call
      )
      root.update!(status: :closed)

      expect(described_class.find_chat(ReActDemo::DemoAgent, account:)).to be_nil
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

    it "exits immediately on a stale run_at — no RunAgent call, no writes" do
      ReAct::Container.enable_stubs!
      ReAct::Container.stub(:signal_factory, ->(**) { instance_double(ReAct::Domain::Ports::InterruptSignal, status: :superseded) })
      allow(ReAct::Application::RunAgent).to receive(:new)

      envelope = described_class.run(chat:, run_at: 1.0, message: "hello")

      expect(envelope[:status]).to eq(:halted)
      expect(envelope[:reason]).to eq(:superseded)
      expect(ReAct::Application::RunAgent).not_to have_received(:new)
      expect(chat.messages).to be_empty
    ensure
      ReAct::Container.unstub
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
      expect(envelope[:message]).to eq("Archive city (city: Berlin) — confirm?")
    end
  end

  describe ".run — confirmation/decision transcript" do
    let(:chat) { described_class.spawn(ReActDemo::DemoAgent, goal: "g", account:) }

    def suspend_chat_on_archive_city!
      message   = chat.messages.create!(role: "assistant", content: "calling archive")
      tool_call = message.tool_calls.create!(
        tool_call_id: "tc-1", name: "archive_city", arguments: {"city" => "Berlin"}
      )
      chat.messages.create!(
        role: "tool",
        content: "awaiting confirmation",
        assistant_tool_call_id: tool_call.id,
        tool_success: nil
      )
    end

    def stub_run_agent(outcome)
      run_agent = instance_double(ReAct::Application::RunAgent, call: outcome)
      allow(ReAct::Application::RunAgent).to receive(:new).and_return(run_agent)
      run_agent
    end

    it "persists the confirmation prompt as a tagged assistant message when a run suspends" do
      suspend_chat_on_archive_city!
      outcome = Success(
        ReAct::Domain::RunOutcome::Suspended.new(
          chat_id: chat.id, reason: :awaiting_confirmation, pending_chat_id: chat.id
        )
      )
      stub_run_agent(outcome)

      described_class.run(chat:, run_at: 1.0)

      recorded = chat.messages.where(kind: "confirmation").sole
      expect(recorded.role).to eq("assistant")
      expect(recorded.content).to eq("Archive city (city: Berlin) — confirm?")
    end

    it "routes the message to RunAgent as the decision when the chat is parked, and tags it" do
      chat.update!(status: :awaiting_confirmation)
      outcome   = Success(ReAct::Domain::RunOutcome::Completed.new(chat_id: chat.id))
      run_agent = stub_run_agent(outcome)

      described_class.run(chat:, run_at: 1.0, message: "approve")

      expect(run_agent).to have_received(:call).with(chat:, run_at: 1.0, decision: "approve")
      recorded = chat.messages.where(kind: "decision").sole
      expect(recorded.role).to eq("user")
      expect(recorded.content).to eq("approve")
    end

    it "orders the decision before messages RunAgent writes while applying it, however long that takes" do
      chat.update!(status: :awaiting_confirmation)
      outcome   = Success(ReAct::Domain::RunOutcome::Completed.new(chat_id: chat.id))
      run_agent = instance_double(ReAct::Application::RunAgent)
      allow(ReAct::Application::RunAgent).to receive(:new).and_return(run_agent)
      allow(run_agent).to receive(:call) do
        sleep 0.05
        chat.messages.create!(role: "assistant", content: "next step")
        outcome
      end

      described_class.run(chat:, run_at: 1.0, message: "approve")

      ordered = chat.messages.reorder(created_at: :asc, id: :asc).pluck(:kind, :content)
      expect(ordered).to eq([["decision", "approve"], [nil, "next step"]])
    end

    it "persists the message as an ordinary untagged user turn when the chat isn't parked" do
      outcome   = Success(ReAct::Domain::RunOutcome::Completed.new(chat_id: chat.id))
      run_agent = stub_run_agent(outcome)

      described_class.run(chat:, run_at: 1.0, message: "What about tomorrow?")

      expect(run_agent).to have_received(:call).with(chat:, run_at: 1.0, decision: nil)
      recorded = chat.messages.by(:user).sole
      expect(recorded.kind).to be_nil
      expect(recorded.content).to eq("What about tomorrow?")
      expect(chat.messages.where(kind: "decision")).to be_empty
    end

    it "does not persist a decision message for a plain non-suspending advance with no message" do
      outcome = Success(ReAct::Domain::RunOutcome::Completed.new(chat_id: chat.id))
      stub_run_agent(outcome)

      described_class.run(chat:, run_at: 1.0)

      expect(chat.messages.where(kind: "decision")).to be_empty
    end

    it "does not persist the sweep's internal expiry decision" do
      chat.update!(status: :awaiting_confirmation)
      outcome = Success(ReAct::Domain::RunOutcome::Completed.new(chat_id: chat.id))
      stub_run_agent(outcome)

      described_class.run(chat:, run_at: 1.0, message: ReAct::Application::ApplyDecision::EXPIRE)

      expect(chat.messages).to be_empty
    end

    it "does not persist a decision when it was never actually applied (invalid_decision failure)" do
      chat.update!(status: :awaiting_confirmation)
      stub_run_agent(Failure[:invalid_decision, "chat #{chat.id} is pending — nothing to decide"])

      described_class.run(chat:, run_at: 1.0, message: "approve")

      expect(chat.messages.where(kind: "decision")).to be_empty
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
