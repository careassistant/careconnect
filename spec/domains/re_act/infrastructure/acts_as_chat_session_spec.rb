# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::LLM::ActsAsChatSession do
  include Dry::Monads[:result]

  let(:account) { create(:account) }
  let(:chat) { ReAct::Chat.create!(account:, goal: "find the code", status: :pending, agent: "DemoAgent") }
  let(:gate) { ReAct::Infrastructure::Gates::SuspendingGate.new }
  let(:signal) { ReAct::Application::Signals::AtomicSignal.new(run_at: 1.0) }
  let(:config) do
    ReAct::Domain::AgentConfig.new(
      name: "demo",
      description: "d",
      model: "mistral-small-latest",
      role_prompt: "You are a test agent.",
      elicitation_prompt: ReAct::Elicitation::ZERO_BUDGET
    )
  end

  subject(:session) { described_class.new(chat:, config:, gate:, signal:) }

  describe "#first_or_continue" do
    it "asks with the goal on a fresh chat" do
      expect(chat).to receive(:ask).with("find the code")
      expect(session.first_or_continue).to eq(Success())
    end

    it "completes when a user message already exists (resume — spike assert 2)" do
      chat.messages.create!(role: "user", content: "find the code")
      expect(chat).to receive(:complete)
      expect(chat).not_to receive(:ask)
      expect(session.first_or_continue).to eq(Success())
    end

    it "completes rather than re-asking, even when the goal changed since the last message " \
       "(AgentTool#reuse already persisted the new goal as a user message)" do
      chat.messages.create!(role: "user", content: "find the code")
      chat.update!(goal: "add hair gel to the order")

      expect(chat).to receive(:complete)
      expect(chat).not_to receive(:ask)
      expect(session.first_or_continue).to eq(Success())
    end
  end

  describe "#continue" do
    it "delegates to chat.complete" do
      expect(chat).to receive(:complete)
      expect(session.continue).to eq(Success())
    end

    it "maps RubyLLM errors to Failure[:llm_error] at this boundary only" do
      allow(chat).to receive(:complete).and_raise(RubyLLM::Error.allocate)
      result = session.continue
      expect(result).to be_failure
      expect(result.failure.first).to eq(:llm_error)
    end
  end

  describe "wiring" do
    it "persists the five-slot system prompt once on a fresh chat" do
      session
      system_messages = chat.messages.where(role: "system")
      expect(system_messages.count).to eq(1)
      expect(system_messages.first.content).to include("ROLE", "REASONING", "ELICITATION POLICY", "OUTPUT")
    end

    it "does not duplicate the system prompt on re-instantiation (resume)" do
      described_class.new(chat:, config:, gate:, signal:)
      described_class.new(chat: chat.reload, config:, gate:, signal:)
      expect(chat.messages.where(role: "system").count).to eq(1)
    end

    it "registers an on_tool_call capture and hands a live reader to each adapter" do
      hooks   = []
      readers = []
      allow(chat).to receive(:on_tool_call) { |&block| hooks << block }
      allow(ReAct::Infrastructure::Tools::RubyLLMToolAdapter)
        .to receive(:new).and_wrap_original do |original, *args, **kwargs|
          readers << kwargs.fetch(:current_tool_call_id)
          original.call(*args, **kwargs)
        end

      described_class.new(chat:, config: config.new(tools: [ReActDemo::LookupTool.new]), gate:, signal:)

      expect(chat).to have_received(:on_tool_call)
      expect(readers).to all(be_a(Proc))
      expect(readers.first.call).to be_nil
      hooks.first.call(double(id: "llm-id-9")) # the gem's ToolCall surface: only .id matters here
      expect(readers.first.call).to eq("llm-id-9")
    end

    it "wires with_schema onto the chat when the config declares an output_schema" do
      expect(chat).to receive(:with_schema).with(Object)
      described_class.new(chat:, config: config.new(output_schema: Object), gate:, signal:)
    end

    it "does not call with_schema when the config declares none" do
      expect(chat).not_to receive(:with_schema)
      session
    end
  end

  describe "tool_success stamping (outcome protocol)" do
    def persist_tool_row
      message   = chat.messages.create!(role: "assistant", content: "calling")
      tool_call = message.tool_calls.create!(tool_call_id: SecureRandom.hex(4), name: "lookup", arguments: {})
      chat.messages.create!(role: "tool", content: "result", parent_tool_call: tool_call)
    end

    it "stamps true for a queued success outcome" do
      session.send(:record_outcome, true)
      row = persist_tool_row
      session.send(:stamp_tool_success, instance_double(RubyLLM::Message, role: :tool))
      expect(row.reload.tool_success).to be(true)
    end

    it "leaves the marker row unstamped for a nil outcome (gate suspension)" do
      session.send(:record_outcome, nil)
      row = persist_tool_row
      session.send(:stamp_tool_success, instance_double(RubyLLM::Message, role: :tool))
      expect(row.reload.tool_success).to be_nil
    end

    it "stamps false when the queue is empty (gem-level unknown-tool error)" do
      row = persist_tool_row
      session.send(:stamp_tool_success, instance_double(RubyLLM::Message, role: :tool))
      expect(row.reload.tool_success).to be(false)
    end

    it "ignores non-tool messages" do
      session.send(:record_outcome, true)
      session.send(:stamp_tool_success, instance_double(RubyLLM::Message, role: :assistant))
      expect(chat.messages.where(role: "tool").where.not(tool_success: nil)).to be_empty
    end
  end
end
