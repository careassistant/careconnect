# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::OrchestratorAgent, :deepseek do
  let(:chat) { create(:assistant_chat) }
  let!(:john) { create(:customer_record, name: "John Smith") }

  describe "tools block" do
    it "returns gate-filtered tools for :customer_ops + :closed" do
      agent        = described_class.new(
        chat: chat,
        category: :customer_ops,
        gate: :closed,
        pending_summary: nil,
        persist_instructions: false
      )
      # Tools live on the underlying RubyLLM::Chat (via to_llm), not on the AR record.
      # `agent.tools` forwards to a private Assistant::Chat#tools; go through to_llm.
      tool_classes = extract_tool_classes(agent.chat.to_llm.tools)
      expect(tool_classes).to contain_exactly(Assistant::Tools::FindCustomer)
    end

    it "returns all customer_ops tools when gate is :open" do
      agent        = described_class.new(
        chat: chat,
        category: :customer_ops,
        gate: :open,
        pending_summary: "create John",
        persist_instructions: false
      )
      tool_classes = extract_tool_classes(agent.chat.to_llm.tools)
      expect(tool_classes).to contain_exactly(
        Assistant::Tools::FindCustomer,
        Assistant::Tools::CreateCustomer,
        Assistant::Tools::UpdateCustomer
      )
    end
  end

  describe "ask (single tool-use turn)" do
    it "calls find_customer when prompted to find John",
      vcr: {
        cassette_name: "assistant/orchestrator_agent/find_john",
        # Body contains non-deterministic customer ID + Faker-generated phone/email
        # from the tool result echoed back to the LLM. Match on method+uri only.
        match_requests_on: %i[method uri]
      } do
      agent    = described_class.new(
        chat: chat,
        category: :customer_ops,
        gate: :closed,
        pending_summary: nil,
        persist_instructions: false
      )
      response = agent.ask("find John")
      expect(response.content).to be_a(String).and(satisfy { |c| c.match?(/john/i) })
    end
  end

  describe "re-instantiation safety (LEAK detection)" do
    # Watchdog test for the ruby_llm 1.14.1 tool-cache leak.
    #
    # Mechanism (verified via Task 1 spike):
    #   - Assistant::Chat#to_llm memoizes the RubyLLM::Chat via `@chat ||= ...`
    #     (ruby_llm/active_record/chat_methods.rb:78-94). `reset_messages!` is
    #     called per turn but `@tools` is NOT cleared.
    #   - RubyLLM::Agent#apply_tools (ruby_llm/agent.rb:192-195) calls
    #     `llm_chat.with_tools(*tools_to_apply)` WITHOUT `replace: true`, AND
    #     early-returns when `tools_to_apply.empty?`. So a turn that should
    #     load zero tools doesn't clear the previous turn's set.
    #
    # Task 20's `Assistant::Orchestrator` works around this by using
    # `OrchestratorAgent.find(chat.id, ...)` (fresh AR load → fresh @chat)
    # instead of `OrchestratorAgent.new(chat: record, ...)`. This test
    # demonstrates the leak using `.new` so that:
    #   - While the upstream bug exists, RSpec marks this PENDING (yellow,
    #     suite stays green).
    #   - If a ruby_llm upgrade fixes the bug, the assertion will pass and
    #     RSpec raises PendingExampleFixedError → suite goes RED. That's the
    #     signal to flip `.find` back to `.new` in Orchestrator and drop the
    #     `pending` call here.
    it "should NOT leak tools when re-instantiated with different gate on same chat" do
      pending("ruby_llm 1.14.1 leaks tools across Agent.new on the same chat — " \
              "see Task 20 / ADR 0014. Delete this `pending` if it starts passing.")

      # Turn 1: gate :open → all 3 customer_ops tools loaded.
      first = described_class.new(
        chat: chat,
        category: :customer_ops, gate: :open,
        pending_summary: "create John",
        persist_instructions: false
      )
      expect(extract_tool_classes(first.chat.to_llm.tools)).to contain_exactly(
        Assistant::Tools::FindCustomer,
        Assistant::Tools::CreateCustomer,
        Assistant::Tools::UpdateCustomer
      )

      # Turn 2 on the SAME chat: :out_of_scope → ToolRegistry returns [].
      # Expectation under "no leak": second.chat.to_llm.tools is empty.
      # Reality on ruby_llm 1.14.1: all 3 tools from turn 1 persist.
      second = described_class.new(
        chat: chat,
        category: :out_of_scope, gate: :closed,
        pending_summary: nil,
        persist_instructions: false
      )
      # WARN: this is the problem, tools should be empty but its NOT
      expect(extract_tool_classes(second.chat.to_llm.tools)).to be_empty
    end
  end

  def extract_tool_classes(tools)
    return tools.values.map(&:class) if tools.respond_to?(:values)

    Array(tools).map(&:class)
  end
end
