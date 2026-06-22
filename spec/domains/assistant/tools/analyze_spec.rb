# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::Analyze do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    it "returns an aggregate result for a valid query" do
      create(:commerce_order)
      result = described_class.new.execute(model: "orders", metric: "count")
      expect(result[:groups]).to eq([{key: "all", value: 1, magnitude: 1.0}])
    end

    it "passes invalid_query through to the caller" do
      result = described_class.new.execute(model: "accounts")
      expect(result[:error]).to eq(:invalid_query)
      expect(result[:detail]).to be_present
    end

    it "wraps an unexpected runtime failure as query_failed" do
      allow(Assistant::Analytics::Query).to receive(:call).and_raise(StandardError, "boom")
      result = described_class.new.execute(model: "orders", metric: "count")
      expect(result[:error]).to eq(:query_failed)
    end

    it "is exposed via ToolRegistry.read_tools" do
      expect(Assistant::ToolRegistry.read_tools).to include(described_class)
    end
  end
end
