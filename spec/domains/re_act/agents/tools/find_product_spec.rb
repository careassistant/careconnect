# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::FindProduct do
  include Dry::Monads[:result]

  let(:tool) { described_class.new }
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "session", depth: 1)
  end

  it_behaves_like "a ReAct tool port"

  it "is not confirmable" do
    expect(tool.confirmable?).to be(false)
  end

  describe "#call" do
    it "returns matches with code, name, sku, price_cents, currency" do
      gel    = create(:catalog_product, name: "Nail Gel Polish")
      result = tool.call(context: tool_context, query: "Nail Gel")

      expect(result.value![:matches].first).to include(
        code: gel.code, name: "Nail Gel Polish", sku: gel.sku, price_cents: gel.price_cents, currency: gel.price_currency
      )
    end

    it "excludes out-of-stock products from the results" do
      create(:catalog_product, :out_of_stock, name: "Out Of Stock Serum")
      result = tool.call(context: tool_context, query: "Out Of Stock Serum")

      expect(result).to eq(Failure[:tool_error, "no product matches for 'Out Of Stock Serum'"])
    end

    it "returns a failure when nothing matches" do
      result = tool.call(context: tool_context, query: "nonexistent-product-zzz")
      expect(result).to eq(Failure[:tool_error, "no product matches for 'nonexistent-product-zzz'"])
    end
  end
end
