# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::FindService do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    context "with a matching name fragment" do
      let!(:haircut) { create(:catalog_service, name: "Haircut Premium") }

      it "returns the match with code and name" do
        result = described_class.new.execute(query: "Haircut")
        expect(result[:matches]).to be_an(Array)
        expect(result[:matches].first).to include(code: haircut.code, name: "Haircut Premium")
      end

      it "includes price_cents and currency" do
        result = described_class.new.execute(query: "Haircut")
        expect(result[:matches].first).to include(:price_cents, :currency)
      end
    end

    context "with no matches" do
      it "returns the no_matches error" do
        result = described_class.new.execute(query: "nonexistent-service-zzz")
        expect(result).to include(error: "no_matches")
      end
    end
  end
end
