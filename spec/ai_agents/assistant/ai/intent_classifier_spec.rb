# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::IntentClassifier, type: :llm_chat do
  describe ".parse" do
    it "returns a single-intent hash" do
      result = described_class.parse('{"intent":"walk_in_session"}')
      expect(result).to eq(intent: :walk_in_session)
    end

    it "downgrades unknown intents to :out_of_scope" do
      result = described_class.parse('{"intent":"banana"}')
      expect(result).to eq(intent: :out_of_scope)
    end

    it "returns multi shape with filtered intents" do
      json = '{"intent":"multi","intents":["queue_customer","banana","walk_in_session"]}'
      result = described_class.parse(json)
      expect(result[:intent]).to eq(:multi)
      expect(result[:intents]).to contain_exactly(:queue_customer, :walk_in_session)
    end

    it "degrades JSON parse errors to :out_of_scope" do
      expect(described_class.parse("not json at all")).to eq(intent: :out_of_scope)
    end

    it "strips markdown code fences before parsing" do
      fenced = "```json\n{\"intent\":\"walk_in_session\"}\n```"
      expect(described_class.parse(fenced)).to eq(intent: :walk_in_session)
    end

    it "strips bare ``` fences without a language tag" do
      fenced = "```\n{\"intent\":\"create_customer\"}\n```"
      expect(described_class.parse(fenced)).to eq(intent: :create_customer)
    end
  end

  describe ".classify (VCR — record manually)" do
    it "classifies a walk-in message", vcr: { cassette_name: "assistant/ai/intent_classifier/walk_in" } do
      result = described_class.classify("start a haircut session for Juan to John")
      expect(result[:intent]).to eq(:walk_in_session)
    end

    it "classifies an out-of-scope message", vcr: { cassette_name: "assistant/ai/intent_classifier/out_of_scope" } do
      result = described_class.classify("delete customer C-JDC permanently")
      expect(result[:intent]).to eq(:out_of_scope)
    end
  end
end
