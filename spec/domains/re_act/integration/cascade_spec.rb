# frozen_string_literal: true

require "rails_helper"
require "dry/container/stub"

RSpec.describe "ReAct cascade (offline)", type: :model do
  let(:account) { create(:account) }
  let(:fence) { ReAct::Application::Signals::AtomicSignal::Fence.new }

  before do
    ReActScripted::Session.reset!
    ReActDemo::ArchiveTool.reset!
    ReAct::Container.enable_stubs!
    ReAct::Container.stub(:session_factory, ReActScripted::Session.factory)
    ReAct::Container.stub(
      :signal_factory,
      # rubocop:disable Lint/UnusedBlockArgument -- keyword contract RunAgent invokes with
      lambda do |root_chat_id:, run_at:|
        ReAct::Application::Signals::AtomicSignal.new(run_at:, fence:)
      end
      # rubocop:enable Lint/UnusedBlockArgument
    )
  end

  after { ReAct::Container.unstub }

  def script_two_level_archive
    ReActScripted::Session.script(
      "ReActDemo::OrchestratorAgent",
      [
        {tool: "demo", args: {"goal" => "Archive the city record for Berlin"}},
        {final: "Delegation complete: Berlin archived."}
      ]
    )
    ReActScripted::Session.script(
      "ReActDemo::DemoAgent",
      [
        {tool: "archive_city", args: {"city" => "Berlin"}},
        {final: "Archived Berlin."}
      ]
    )
  end

  it "cascades a grandchild-level gate suspension to a root envelope (spec assert 7, up-leg)" do
    script_two_level_archive
    chat = ReAct.spawn(ReActDemo::OrchestratorAgent, goal: "Archive Berlin", account:)

    envelope = ReAct.run(chat:, run_at: 1.0)

    child = chat.sub_chats.sole
    expect(envelope[:status]).to eq(:awaiting_confirmation)
    expect(envelope[:chat_id]).to eq(chat.id)
    expect(envelope[:pending_chat_id]).to eq(child.id)
    expect(envelope[:chain]).to eq(%w[demo_orchestrator demo])
    expect(envelope[:pending_tool]).to eq("archive_city")
    expect(envelope[:pending_args]).to eq({"city" => "Berlin"})
    expect(envelope[:options].map { |option| option[:value] }).to eq(%w[approve deny])

    expect(chat.reload.status).to eq("blocked")
    expect(child.reload.status).to eq("awaiting_confirmation")
    expect(ReActDemo::ArchiveTool.invocations).to be_empty
    # Both the delegation Action (parent) and the gated Action (child) stay pending:
    expect(chat.pending_tool_call.name).to eq("demo")
    expect(child.pending_tool_call.name).to eq("archive_city")
  end

  it "approve descends via spawning_tool_call, executes frozen args once, and unwinds (assert 7)" do
    script_two_level_archive
    agent_tool = ReActDemo::OrchestratorAgent.config.tools.find { |tool| tool.name == "demo" }
    allow(agent_tool).to receive(:call).and_call_original

    chat = ReAct.spawn(ReActDemo::OrchestratorAgent, goal: "Archive Berlin", account:)
    ReAct.run(chat:, run_at: 1.0)

    envelope = ReAct.run(chat:, run_at: 2.0, message: "approve")

    child = chat.sub_chats.sole
    expect(ReActDemo::ArchiveTool.invocations).to eq([{city: "Berlin"}])
    expect(envelope[:status]).to eq(:completed)
    expect(envelope[:message]).to eq("Delegation complete: Berlin archived.")
    expect(child.reload.status).to eq("active") # AgentTool#call: reusable, not terminal
    expect(chat.reload.status).to eq("completed")
    # The delegation observation carries the child's final answer:
    expect(chat.messages.where(role: "tool").order(:id).last.content).to eq("Archived Berlin.")
    # The frozen goal from the persisted ToolCall arguments threads through the
    # replayed descent call, separate from the decision string (Task 8 review):
    expect(agent_tool).to have_received(:call).with(
      context: an_instance_of(ReAct::Domain::Ports::ToolContext),
      goal: "Archive the city record for Berlin",
      decision: "approve"
    )
  end

  it "deny at depth 2 makes the deepest chat replan and the tree still completes (assert 8)" do
    ReActScripted::Session.script(
      "ReActDemo::OrchestratorAgent",
      [
        {tool: "demo", args: {"goal" => "Archive the city record for Berlin"}},
        {final: "Done, without archiving."}
      ]
    )
    ReActScripted::Session.script(
      "ReActDemo::DemoAgent",
      [
        {tool: "archive_city", args: {"city" => "Berlin"}},
        {final: "Understood — leaving Berlin unarchived."}
      ]
    )
    chat = ReAct.spawn(ReActDemo::OrchestratorAgent, goal: "Archive Berlin", account:)
    ReAct.run(chat:, run_at: 1.0)

    envelope = ReAct.run(chat:, run_at: 2.0, message: "no thanks")

    child  = chat.sub_chats.sole
    expect(ReActDemo::ArchiveTool.invocations).to be_empty
    expect(envelope[:status]).to eq(:completed)
    denial = child.messages.where(role: "tool").order(:id).first.reload
    expect(denial.content).to include("User denied: archive_city")
    expect(denial.content).to include("— no thanks")
    expect(denial.tool_success).to be(false)
  end

  it "answers an ask_user question and the run continues (spec §7.4/§9.3)" do
    ReActScripted::Session.script(
      "ReActDemo::AskerAgent",
      [
        {tool: "ask_user", args: {"question" => "Which city?", "options" => %w[Paris Berlin]}},
        {tool: "lookup", args: {"city" => "Berlin"}},
        {final: "Berlin's code is AQ-12."}
      ]
    )
    chat = ReAct.spawn(ReActDemo::AskerAgent, goal: "Find the code for the city I mean", account:)

    parked = ReAct.run(chat:, run_at: 1.0)
    expect(parked[:status]).to eq(:awaiting_input)
    expect(parked[:question]).to eq("Which city?")
    expect(parked[:options].map { |option| option[:label] }).to eq(%w[Paris Berlin])
    expect(chat.reload.status).to eq("awaiting_input")

    envelope = ReAct.run(chat:, run_at: 2.0, message: "Berlin")
    expect(envelope[:status]).to eq(:completed)
    answer   = chat.messages.where(role: "tool").order(:id).first.reload
    expect(answer.content).to eq("Berlin")
    expect(answer.tool_success).to be(true)
  end

  it "a double-clicked resume loses the fence and writes nothing (spec §8.2)" do
    script_two_level_archive
    chat = ReAct.spawn(ReActDemo::OrchestratorAgent, goal: "Archive Berlin", account:)
    ReAct.run(chat:, run_at: 1.0)

    ReAct.run(chat:, run_at: 3.0, message: "approve")
    stale = ReAct.run(chat:, run_at: 2.0, message: "approve")

    expect(stale[:status]).to eq(:halted)
    expect(stale[:reason]).to eq(:superseded)
    expect(ReActDemo::ArchiveTool.invocations.size).to eq(1)
    # The stale call's own "approve" message must not land in the transcript
    # either — the loser writes nothing (spec §8.2 rule 3), not even a plain
    # message, since it was never a real turn.
    expect(chat.messages.by(:user).where(kind: nil)).to be_empty
  end

  it "a depth-capped sub-agent hard-fails into a parent observation (spec depth guard)" do
    depth_capped = Class.new do
      def self.name = "ReActTemp::DepthCappedAgent"

      def self.config
        @config ||= ReAct::Domain::AgentConfig.new(
          name: "depth_capped",
          description: "always too deep",
          model: "mistral-small-latest",
          role_prompt: "r",
          elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
          policy: ReAct::Domain::Policy.new(max_depth: 0)
        )
      end
    end
    stub_const("ReActTemp::DepthCappedAgent", depth_capped)
    ReAct::Agents::Registry.register(:depth_capped, depth_capped)

    parent = Class.new do
      def self.name = "ReActTemp::DepthParent"

      def self.config
        @config ||= ReAct::Domain::AgentConfig.new(
          name: "depth_parent",
          description: "delegates too deep",
          model: "mistral-small-latest",
          role_prompt: "r",
          elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
          tools: [ReAct::Infrastructure::Tools::AgentTool.new(agent_ref: :depth_capped)],
          policy: ReAct::Domain::Policy.new(max_steps: 4)
        )
      end
    end
    stub_const("ReActTemp::DepthParent", parent)
    ReAct::Agents::Registry.register(:depth_parent, parent)

    ReActScripted::Session.script(
      "ReActTemp::DepthParent",
      [
        {tool: "depth_capped", args: {"goal" => "anything"}},
        {final: "Could not delegate — reporting directly."}
      ]
    )

    chat     = ReAct.spawn(parent, goal: "delegate", account:)
    envelope = ReAct.run(chat:, run_at: 1.0)

    expect(envelope[:status]).to eq(:completed)
    observation = chat.messages.where(role: "tool").order(:id).first
    expect(observation.content).to include("sub-agent failed (max_depth)")
    expect(observation.tool_success).to be(false)
  ensure
    ReAct::Agents::Registry.unregister(:depth_capped)
    ReAct::Agents::Registry.unregister(:depth_parent)
  end
end
