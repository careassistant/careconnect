# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Analyze do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "analytics", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    it "returns an aggregate result for a valid query" do
      create(:commerce_order)
      result = tool.call(context: tool_context, model: "orders", metric: "count")
      expect(result.value![:groups]).to eq([{key: "all", value: 1, magnitude: 1.0}])
    end

    it "returns a failure for an invalid model" do
      result = tool.call(context: tool_context, model: "accounts")
      expect(result.failure?).to be(true)
      expect(result.failure[0]).to eq(:tool_error)
      expect(result.failure[1]).to be_present
    end

    it "wraps an unexpected runtime failure" do
      allow(Assistant::Analytics::Query).to receive(:call).and_raise(StandardError, "boom")
      result = tool.call(context: tool_context, model: "orders", metric: "count")
      expect(result).to eq(Failure[:tool_error, "analytics query failed: boom"])
    end
  end
end
