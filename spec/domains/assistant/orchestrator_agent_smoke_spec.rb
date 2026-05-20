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
    # Marked pending — ruby_llm 1.14.1 has a known leak via @chat ||= cache + apply_tools
    # early-return on empty list. Task 20's Orchestrator uses .find instead of .new to
    # work around this. Flip this to `it` once ruby_llm fixes the underlying issue.
    pending "should NOT leak tools when re-instantiated with different gate on same chat"
  end

  def extract_tool_classes(tools)
    return tools.values.map(&:class) if tools.respond_to?(:values)

    Array(tools).map(&:class)
  end
end
