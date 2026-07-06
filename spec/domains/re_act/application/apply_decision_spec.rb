# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Application::ApplyDecision do
  include Dry::Monads[:result]

  let(:account) { create(:account) }
  let(:config) { ReActDemo::DemoAgent.config }

  def parked_chat(status:, tool: "archive_city", args: {"city" => "Berlin"})
    chat      = ReAct::Chat.create!(
      account:,
      agent: "ReActDemo::DemoAgent",
      goal: "archive Berlin",
      depth: 0,
      status:
    )
    message   = chat.messages.create!(role: "assistant", content: "calling #{tool}")
    tool_call = message.tool_calls.create!(tool_call_id: "tc-1", name: tool, arguments: args)
    chat.messages.create!(
      role: "tool",
      content: "awaiting confirmation for tool '#{tool}'",
      assistant_tool_call_id: tool_call.id,
      tool_success: nil
    )
    chat
  end

  before { ReActDemo::ArchiveTool.reset! }

  describe "approve" do
    it "executes the frozen args exactly as persisted and stamps success" do
      chat = parked_chat(status: :awaiting_confirmation)

      result = described_class.new.call(chat:, decision: "approve", config:, run_at: 2.0)

      expect(result).to be_success
      expect(ReActDemo::ArchiveTool.invocations).to eq([{city: "Berlin"}])
      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.tool_success).to be(true)
      expect(marker.content).to eq("archived Berlin")
      expect(chat.pending_marker).to be_nil
    end

    it "re-checks allowed? at execution time and stamps not-authorized instead" do
      forbidden = Class.new(ReAct::Domain::Ports::Tool) do
        include Dry::Monads[:result]
        def name = "archive_city"
        def description = "d"
        def schema = {}
        def allowed?(_context) = false
        def call(context:, **) = Success("should never run") # rubocop:disable Lint/UnusedMethodArgument
      end
      config    = ReAct::Domain::AgentConfig.new(
        name: "t",
        description: "d",
        model: "m",
        role_prompt: "r",
        elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
        tools: [forbidden.new]
      )
      chat      = parked_chat(status: :awaiting_confirmation)

      described_class.new.call(chat:, decision: "approve", config:, run_at: 2.0)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.tool_success).to be(false)
      expect(marker.content).to include("not authorized")
    end
  end

  describe "deny (deny-by-default)" do
    it "stamps a denial for the reserved 'deny' value; the tool never runs" do
      chat = parked_chat(status: :awaiting_confirmation)

      described_class.new.call(chat:, decision: "deny", config:, run_at: 2.0)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.tool_success).to be(false)
      expect(marker.content).to eq(%(User denied: archive_city({"city":"Berlin"})))
      expect(ReActDemo::ArchiveTool.invocations).to be_empty
    end

    it "appends free text so the model can steer its replan" do
      chat = parked_chat(status: :awaiting_confirmation)

      described_class.new.call(chat:, decision: "no, archive Paris instead", config:, run_at: 2.0)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.content).to include("— no, archive Paris instead")
      expect(marker.tool_success).to be(false)
    end

    it "stamps the distinguishable expiry text for the EXPIRE decision" do
      chat = parked_chat(status: :awaiting_confirmation)

      described_class.new.call(chat:, decision: described_class::EXPIRE, config:, run_at: 2.0)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.content).to match(/approval expired after/)
      expect(marker.tool_success).to be(false)
    end
  end

  describe "answer" do
    it "stamps the user's answer as the ask_user result" do
      chat = parked_chat(
        status: :awaiting_input,
        tool: "ask_user",
        args: {"question" => "Which city?"}
      )

      described_class.new.call(chat:, decision: "Berlin", config:, run_at: 2.0)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.content).to eq("Berlin")
      expect(marker.tool_success).to be(true)
    end

    it "stamps a distinguishable expiry observation for EXPIRE, not a fabricated answer" do
      chat = parked_chat(
        status: :awaiting_input,
        tool: "ask_user",
        args: {"question" => "Which city?"}
      )

      described_class.new.call(chat:, decision: described_class::EXPIRE, config:, run_at: 2.0)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.content).to match(/question expired after/)
      expect(marker.content).not_to eq(described_class::EXPIRE)
      expect(marker.tool_success).to be(false)
    end
  end

  describe "approve of a confirmable delegation" do
    def delegation_port(result, name: "archive_city")
      Class.new(ReAct::Domain::Ports::Tool) do
        include Dry::Monads[:result]
        define_method(:name) { name }
        def description = "d"
        def schema = {}
        def delegation? = true
        def allowed?(_context) = true
        define_method(:call) { |context:, **| result } # rubocop:disable Lint/UnusedBlockArgument
      end.new
    end

    def config_with(port)
      ReAct::Domain::AgentConfig.new(
        name: "t",
        description: "d",
        model: "m",
        role_prompt: "r",
        elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET,
        policy: ReAct::Domain::Policy.new(step_timeout: 1),
        tools: [port]
      )
    end

    it "does not wrap the port call in the step timeout" do
      config = config_with(delegation_port(Success("child done")))
      chat   = parked_chat(status: :awaiting_confirmation)
      expect(Timeout).not_to receive(:timeout)

      described_class.new.call(chat:, decision: "approve", config:, run_at: 2.0)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.content).to eq("child done")
      expect(marker.tool_success).to be(true)
    end

    it "propagates a Success(Suspended) result without stamping the marker" do
      suspended        = ReAct::Domain::RunOutcome::Suspended.new(
        chat_id: 42, reason: :awaiting_confirmation, pending_chat_id: 43
      )
      config           = config_with(delegation_port(Success(suspended)))
      chat             = parked_chat(status: :awaiting_confirmation)
      original_marker  = chat.messages.where(role: "tool").order(:id).last
      original_content = original_marker.content

      result = described_class.new.call(chat:, decision: "approve", config:, run_at: 2.0)

      expect(result).to eq(Success(suspended))
      marker = original_marker.reload
      expect(marker.tool_success).to be_nil
      expect(marker.content).to eq(original_content)
    end
  end

  it "fails :invalid_decision when the chat has no pending marker" do
    chat = ReAct::Chat.create!(
      account:,
      agent: "ReActDemo::DemoAgent",
      goal: "g",
      depth: 0,
      status: :awaiting_confirmation
    )

    result = described_class.new.call(chat:, decision: "approve", config:, run_at: 2.0)
    expect(result.failure.first).to eq(:invalid_decision)
  end

  describe "#stamp_pending" do
    it "stamps the pending marker with arbitrary content" do
      chat = parked_chat(status: :blocked, tool: "demo", args: {"goal" => "child goal"})

      described_class.new.stamp_pending(chat, content: "child answer", success: true)

      marker = chat.messages.where(role: "tool").order(:id).last.reload
      expect(marker.content).to eq("child answer")
      expect(marker.tool_success).to be(true)
    end
  end
end
