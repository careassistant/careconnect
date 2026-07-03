# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ReactAgent::StepTurn do
  describe ".from" do
    it "builds a StepTurn from a Hash content payload, decoding the JSON action_input string" do
      content = {"thought" => "t", "action" => "find_customer", "action_input" => '{"query":"Bob"}', "answer" => ""}

      step = described_class.from(content)

      expect(step).to be_a(described_class)
      expect(step.thought).to eq("t")
      expect(step.action).to eq("find_customer")
      expect(step.action_input).to eq({"query" => "Bob"})
      expect(step.answer).to eq("")
      expect(step).not_to be_final
    end

    it "parses a JSON string content payload the same way" do
      content = {"thought" => "t", "action" => "final_answer", "action_input" => "", "answer" => "hi"}.to_json

      step = described_class.from(content)

      expect(step.answer).to eq("hi")
      expect(step).to be_final
    end

    it "passes an already-decoded action_input Hash through unchanged (the persisted-step-snapshot shape)" do
      content = {
        "thought" => "t",
        "action" => "queue_customer",
        "action_input" => {"customer_code" => "CABC1"},
        "answer" => ""
      }

      step = described_class.from(content)

      expect(step.action_input).to eq({"customer_code" => "CABC1"})
    end

    it "returns nil for an action outside the known ACTIONS enum" do
      content = {"thought" => "t", "action" => "delete_everything", "action_input" => "", "answer" => ""}

      expect(described_class.from(content)).to be_nil
    end

    it "returns nil for unparseable content" do
      expect(described_class.from("not json {{{")).to be_nil
    end
  end

  describe ".parse_action_input" do
    it "passes a Hash through unchanged" do
      expect(described_class.parse_action_input({"a" => 1})).to eq({"a" => 1})
    end

    it "decodes a JSON object string" do
      expect(described_class.parse_action_input('{"query":"Bob"}')).to eq({"query" => "Bob"})
    end

    it "returns an empty Hash for blank input" do
      expect(described_class.parse_action_input("")).to eq({})
      expect(described_class.parse_action_input(nil)).to eq({})
    end

    it "returns an empty Hash for unparseable or non-object JSON" do
      expect(described_class.parse_action_input("not json")).to eq({})
      expect(described_class.parse_action_input("[1,2,3]")).to eq({})
    end
  end

  describe "#final?" do
    it "is true only for the final_answer action" do
      step = described_class.new(thought: "", action: "final_answer", action_input: {}, answer: "done")
      expect(step).to be_final
    end
  end

  describe "#to_h" do
    it "round-trips through .from (the ai_session persistence shape)" do
      step     = described_class.from(
        {
          "thought" => "t",
          "action" => "list_queue",
          "action_input" => "{}",
          "answer" => ""
        }
      )
      restored = described_class.from(step.to_h.transform_keys(&:to_s))

      expect(restored.action).to eq(step.action)
      expect(restored.action_input).to eq(step.action_input)
    end
  end
end
