# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::DialogueEntities do
  # A tool-call double: name + a result message whose content is the JSON payload.
  def tool_call(name, result)
    double(name: name, result: double(content: result.is_a?(String) ? result : result.to_json))
  end

  def chat_with(*tool_calls)
    double("chat", all_tool_calls: tool_calls)
  end

  describe ".for" do
    it "maps personal pronouns to the most recent customer name" do
      chat = chat_with(tool_call("find_customer", {"matches" => [{"full_name" => "Maria"}]}))
      expect(described_class.for(chat)).to eq("her" => "Maria", "him" => "Maria", "them" => "Maria")
    end

    it "uses the newest customer when several were resolved" do
      chat = chat_with(
        tool_call("find_customer", {"matches" => [{"full_name" => "Maria"}]}),
        tool_call("find_customer", {"matches" => [{"full_name" => "Carl"}]})
      )
      expect(described_class.for(chat).values.uniq).to eq(["Carl"])
    end

    it "falls back to the provider when no customer is present" do
      chat = chat_with(tool_call("find_provider", {"matches" => [{"full_name" => "Alice"}]}))
      expect(described_class.for(chat)).to eq("her" => "Alice", "him" => "Alice", "them" => "Alice")
    end

    it "prefers the customer over the provider as the pronoun subject" do
      chat = chat_with(
        tool_call("find_provider", {"matches" => [{"full_name" => "Alice"}]}),
        tool_call("find_customer", {"matches" => [{"full_name" => "Maria"}]})
      )
      expect(described_class.for(chat).values.uniq).to eq(["Maria"])
    end

    it "reads customer_name from a transfer_customer result" do
      chat = chat_with(tool_call("transfer_customer", {"customer_name" => "Pedro"}))
      expect(described_class.for(chat)["her"]).to eq("Pedro")
    end

    it "resolves a customer_code from a tool without a clean name key" do
      allow(Customer::Record).to receive(:find_by_hashid).with("C-ABC").and_return(double(full_name: "Jane"))
      chat = chat_with(tool_call("queue_customer", {"customer_code" => "C-ABC"}))
      expect(described_class.for(chat)["them"]).to eq("Jane")
    end

    it "returns {} when nothing is resolvable" do
      expect(described_class.for(chat_with)).to eq({})
      expect(described_class.for(chat_with(tool_call("list_queue", {"queue" => []})))).to eq({})
    end

    it "skips tool calls with malformed result content" do
      chat = chat_with(
        tool_call("find_customer", "not json"),
        tool_call("find_customer", {"matches" => [{"full_name" => "Maria"}]})
      )
      expect(described_class.for(chat)["her"]).to eq("Maria")
    end
  end
end
