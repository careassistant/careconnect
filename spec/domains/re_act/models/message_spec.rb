# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Message do
  let(:chat) { ReAct::Chat.create!(account: create(:account), goal: "g", status: :pending) }

  it "persists to assistant_messages and returns ReAct classes from associations" do
    message   = chat.messages.create!(role: "assistant", content: "thinking")
    tool_call = message.tool_calls.create!(tool_call_id: "tc-1", name: "lookup", arguments: {"city" => "Paris"})

    expect(described_class.table_name).to eq("assistant_messages")
    expect(message).to be_a(described_class)
    expect(tool_call).to be_a(ReAct::ToolCall)
    expect(message.chat).to be_a(ReAct::Chat)
  end

  it "links a tool-result row to its ToolCall via parent_tool_call" do
    message   = chat.messages.create!(role: "assistant", content: "calling")
    tool_call = message.tool_calls.create!(tool_call_id: "tc-2", name: "lookup", arguments: {})
    result    = chat.messages.create!(role: "tool", content: "ok", parent_tool_call: tool_call, tool_success: true)

    expect(result.reload.parent_tool_call).to eq(tool_call)
    expect(result.tool_success).to be(true)
  end

  describe ".without_tool_calls" do
    it "returns only messages with no associated tool calls" do
      with_calls    = chat.messages.create!(role: "assistant", content: "calling")
      with_calls.tool_calls.create!(tool_call_id: "tc-3", name: "lookup", arguments: {})
      without_calls = chat.messages.create!(role: "assistant", content: "answer")

      expect(described_class.without_tool_calls).to contain_exactly(without_calls)
    end
  end

  it "is readable as an Assistant::Message on the same row (shared table)" do
    message = chat.messages.create!(role: "user", content: "hi")
    expect(Assistant::Message.find(message.id).content).to eq("hi")
  end
end
