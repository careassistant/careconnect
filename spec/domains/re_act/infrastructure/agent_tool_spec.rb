# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Tools::AgentTool do
  include Dry::Monads[:result]

  let(:account) { create(:account) }
  let(:parent) do
    ReAct::Chat.create!(
      account:,
      agent: "ReActDemo::DemoAgent",
      goal: "parent goal",
      depth: 0,
      status: :running
    )
  end
  let(:tool_call) do
    message = parent.messages.create!(role: "assistant", content: "delegating")
    message.tool_calls.create!(
      tool_call_id: "tc-del-1",
      name: "demo",
      arguments: {"goal" => "child goal"}
    )
  end
  let(:context) do
    ReAct::Domain::Ports::ToolContext.new(
      chat: parent,
      user: account,
      agent_name: parent.agent,
      depth: 0,
      tool_call:,
      run_at: 1.0
    )
  end

  def tool(runner:)
    described_class.new(agent_ref: :demo, runner:)
  end

  def completed_for(chat_id) = Success(ReAct::Domain::RunOutcome::Completed.new(chat_id:))

  it_behaves_like "a ReAct tool port" do
    let(:tool) { described_class.new(agent_ref: :demo) }
    let(:tool_context) { context }
  end

  it "is a delegation and is not confirmable by default" do
    subject = described_class.new(agent_ref: :demo)
    expect(subject.delegation?).to be(true)
    expect(subject.confirmable?).to be(false)
    expect(described_class.new(agent_ref: :demo, confirmable: true).confirmable?).to be(true)
  end

  it "takes its description from the registry, overridable per composition" do
    expect(described_class.new(agent_ref: :demo).description)
      .to eq(ReActDemo::DemoAgent.config.description)
    expect(described_class.new(agent_ref: :demo, description: "custom").description).to eq("custom")
  end

  describe "#call" do
    it "spawns the child chat keyed by spawning_tool_call and runs it" do
      seen   = nil
      runner = lambda do |chat:, run_at:, decision:|
        seen = {chat:, run_at:, decision:}
        chat.messages.create!(role: "assistant", content: "child answer")
        completed_for(chat.id)
      end

      result = tool(runner:).call(context:, goal: "child goal")

      child = ReAct::Chat.find_by(spawning_tool_call_id: tool_call.id)
      expect(child.parent).to eq(parent)
      expect(child.agent).to eq("ReActDemo::DemoAgent")
      expect(child.goal).to eq("child goal")
      expect(child.depth).to eq(1)
      expect(child.account).to eq(account)
      expect(seen).to eq(chat: child, run_at: 1.0, decision: nil)
      expect(result).to eq(Success("child answer"))
    end

    it "finds the existing child on re-invocation (resume descent is idempotent)" do
      runner  = lambda do |chat:, **|
        chat.messages.create!(role: "assistant", content: "done") if chat.messages.none? { |m| m.role == "assistant" }
        completed_for(chat.id)
      end
      subject = tool(runner:)

      subject.call(context:, goal: "child goal")
      expect { subject.call(context:, goal: "child goal") }
        .not_to change(ReAct::Chat, :count)
    end

    it "returns the Suspended outcome untouched (the propagate signal)" do
      suspended = ReAct::Domain::RunOutcome::Suspended.new(
        chat_id: parent.id, reason: :awaiting_confirmation, pending_chat_id: 42
      )
      result    = tool(runner: ->(**) { Success(suspended) }).call(context:, goal: "child goal")
      expect(result).to eq(Success(suspended))
    end

    it "maps a child hard failure to a tool_error observation" do
      result = tool(runner: ->(**) { Failure[:max_depth, "too deep"] })
        .call(context:, goal: "child goal")
      expect(result).to eq(Failure[:tool_error, "sub-agent failed (max_depth): too deep"])
    end

    it "marshals the child's structured data as trailing JSON alongside the message" do
      runner = lambda do |chat:, **|
        chat.messages.create!(
          role: "assistant",
          content: nil,
          content_raw: {"message" => "found it", "confidence" => 0.9}
        )
        completed_for(chat.id)
      end

      result = tool(runner:).call(context:, goal: "child goal")

      expect(result).to eq(Success(%(found it\n{"confidence":0.9})))
    end

    it "fires re_act.delegate when spawning the child" do
      events = []
      ActiveSupport::Notifications.subscribe("re_act.delegate") { |*, payload| events << payload }
      runner = lambda do |chat:, **|
        chat.messages.create!(role: "assistant", content: "child answer")
        completed_for(chat.id)
      end

      tool(runner:).call(context:, goal: "child goal")

      child = ReAct::Chat.find_by(spawning_tool_call_id: tool_call.id)
      expect(events).to eq([{parent_chat_id: parent.id, child_chat_id: child.id, agent_name: "ReActDemo::DemoAgent"}])
    ensure
      ActiveSupport::Notifications.unsubscribe("re_act.delegate")
    end

    it "raises ConcurrentDelegation when another child is already in flight" do
      other_call = parent.messages.create!(role: "assistant", content: "other")
        .tool_calls.create!(tool_call_id: "tc-other", name: "demo", arguments: {})
      ReAct::Chat.create!(
        account:,
        agent: "ReActDemo::DemoAgent",
        goal: "other",
        parent:,
        spawning_tool_call: other_call,
        depth: 1,
        status: :running
      )

      expect { tool(runner: ->(**) { completed_for(1) }).call(context:, goal: "child goal") }
        .to raise_error(ReAct::Domain::Errors::ConcurrentDelegation)
    end
  end
end
