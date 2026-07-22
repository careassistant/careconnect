# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::Reranker do
  describe ".rank guards (no model load)" do
    it "returns [] for a blank query" do
      expect(described_class.rank("  ", ["a doc"])).to eq([])
    end

    it "returns [] for empty documents" do
      expect(described_class.rank("a query", [])).to eq([])
    end
  end

  describe ".rank (real model)", :reranker do
    it "ranks a relevant document above an unrelated one" do
      result = described_class.rank("Who created Ruby?", ["Matz created the Ruby language", "Bananas are yellow"])
      expect(result.first[:text]).to eq("Matz created the Ruby language")
      expect(result.first[:score]).to be > result.last[:score]
    end
  end
end
