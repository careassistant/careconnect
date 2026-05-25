# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::CategoryClassifier do
  describe ".classify — hybrid routing" do
    context "when CentroidClassifier is confident" do
      it "returns the centroid result without calling Mistral" do
        allow(Assistant::CentroidClassifier).to receive(:classify).with("find Bob").and_return(:customer_ops)
        expect(RubyLLM).not_to receive(:chat)
        expect(described_class.classify("find Bob")).to eq(:customer_ops)
      end

      it "returns :multi when centroid detects multi-intent" do
        allow(Assistant::CentroidClassifier).to receive(:classify).and_return(:multi)
        expect(RubyLLM).not_to receive(:chat)
        expect(described_class.classify("add John and queue him")).to eq(:multi)
      end
    end

    context "when CentroidClassifier returns nil" do
      it "falls back to the LLM classifier" do
        allow(Assistant::CentroidClassifier).to receive(:classify).and_return(nil)
        allow(RubyLLM).to receive(:chat).and_return(
          double(with_instructions: double(with_schema: double(ask: double(content: {"category" => "out_of_scope"}))))
        )
        expect(described_class.classify("delete everything")).to eq(:out_of_scope)
      end
    end
  end
end

RSpec.describe Assistant::CategoryClassifier, :mistral do
  before { allow(Assistant::CentroidClassifier).to receive(:classify).and_return(nil) }

  describe "CATEGORIES" do
    it "contains the six category symbols" do
      expect(described_class::CATEGORIES).to contain_exactly(
        :customer_ops, :session_ops, :report, :multi, :meta, :out_of_scope
      )
    end
  end

  describe ".classify" do
    cases = {
      "add John Smith" => :customer_ops,
      "update Alice's phone" => :customer_ops,
      "find Bob" => :customer_ops,
      "walk-in John with Alice" => :session_ops,
      "queue Carl" => :session_ops,
      "who's waiting?" => :session_ops,
      "finish session S-ABC" => :session_ops,
      "report" => :report,
      "status update" => :report,
      "how's today going" => :report,
      "give me today's stats" => :report,
      "summary" => :report,
      "add John and queue him" => :multi,
      "what can you do?" => :meta,
      "help" => :meta,
      "delete customer" => :out_of_scope,
      "export today's sales" => :out_of_scope
    }

    cases.each do |message, expected|
      it "classifies #{message.inspect} as :#{expected}",
        vcr: {cassette_name: "assistant/category_classifier/#{expected}_#{message.parameterize}"} do
        expect(described_class.classify(message)).to eq(expected)
      end
    end

    it "defaults to :out_of_scope when ruby_llm raises" do
      allow(RubyLLM).to receive(:chat).and_raise(StandardError, "boom")
      expect(described_class.classify("anything")).to eq(:out_of_scope)
    end
  end
end
