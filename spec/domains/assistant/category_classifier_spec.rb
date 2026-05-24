# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::CategoryClassifier, :mistral do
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
