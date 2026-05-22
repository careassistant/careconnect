# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::FindProduct do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    context "with a matching name fragment" do
      let!(:gel) { create(:catalog_product, name: "Hair Gel Premium", code: "PRD-GEL") }

      it "returns the match with code, name, sku, price_cents, currency" do
        result = described_class.new.execute(query: "Hair Gel")
        expect(result[:matches]).to be_an(Array)
        expect(result[:matches].first).to include(
          code: gel.code,
          name: "Hair Gel Premium",
          sku: gel.sku,
          price_cents: gel.price_cents,
          currency: gel.price_currency
        )
      end
    end

    context "with an out-of-stock product matching the query" do
      let!(:oos) { create(:catalog_product, :out_of_stock, name: "Rare Serum", code: "PRD-SRM") }

      it "does not include out-of-stock products in results" do
        result = described_class.new.execute(query: "Rare Serum")
        expect(result).to include(error: "no_matches")
      end
    end

    context "with no matching products" do
      it "returns no_matches error" do
        result = described_class.new.execute(query: "nonexistent-product-zzz")
        expect(result).to include(error: "no_matches")
      end
    end
  end
end
