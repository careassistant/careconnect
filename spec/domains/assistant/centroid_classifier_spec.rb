# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::CentroidClassifier do
  # Helper: build a unit vector of given dimension pointing mostly in one direction.
  def unit_vec(size, hot_index, value: 0.9)
    Array.new(size, 0.05).tap { |v| v[hot_index] = value }
  end

  let(:dim) { 10 }

  before do
    # Each category gets a centroid pointing in a distinct direction.
    # Driven by EXAMPLES.keys so new categories automatically get a unique centroid.
    category_vecs = Assistant::CategoryCentroids::EXAMPLES.keys.each_with_index.to_h do |cat, i|
      [cat, unit_vec(dim, i)]
    end
    allow(Assistant::CategoryCentroids).to receive(:for) { |cat| category_vecs[cat] }
  end

  describe ".classify" do
    context "when message embedding is close to one centroid" do
      it "returns that category" do
        allow(Assistant::Embedder).to receive(:call).and_return(unit_vec(dim, 0))
        expect(described_class.classify("find Bob")).to eq(:customer_ops)
      end
    end

    context "when message embedding is close to two centroids simultaneously" do
      # Orthogonal unit centroids (used in the outer before block) cap dual-cosine at ~0.75,
      # below CONFIDENCE_THRESHOLD. Override with correlated centroids so two scores can
      # simultaneously reach >= 0.80.
      #
      # customer_ops = [1, 0, 0, ...], session_ops = [0.6, 0.8, 0, ...]
      # multi_vec    = [0.9, 0.4, 0, ...]
      #   cosine(multi, customer_ops) ≈ 0.914  ✓
      #   cosine(multi, session_ops)  ≈ 0.873  ✓
      before do
        allow(Assistant::CategoryCentroids).to receive(:for).with(:customer_ops).and_return([1.0, 0.0] + Array.new(dim - 2, 0.0))
        allow(Assistant::CategoryCentroids).to receive(:for).with(:session_ops).and_return([0.6, 0.8] + Array.new(dim - 2, 0.0))
        allow(Assistant::CategoryCentroids).to receive(:for).with(:analytics).and_return([0.0, 0.0, 1.0] + Array.new(dim - 3, 0.0))
        allow(Assistant::CategoryCentroids).to receive(:for).with(:meta).and_return([0.0, 0.0, 0.0, 1.0] + Array.new(dim - 4, 0.0))
      end

      it "returns :multi" do
        multi_vec = [0.9, 0.4] + Array.new(dim - 2, 0.0)
        allow(Assistant::Embedder).to receive(:call).and_return(multi_vec)
        expect(described_class.classify("add John and queue him")).to eq(:multi)
      end
    end

    context "when no centroid clears the confidence threshold" do
      it "returns nil so the caller falls back to LLM" do
        # All dimensions equally low → low similarity to every centroid
        flat_vec = Array.new(dim, 0.1)
        allow(Assistant::Embedder).to receive(:call).and_return(flat_vec)
        expect(described_class.classify("delete all records")).to be_nil
      end
    end

    context "when Embedder raises" do
      it "returns nil" do
        allow(Assistant::Embedder).to receive(:call).and_raise(Assistant::Embedder::Error, "boom")
        expect(described_class.classify("anything")).to be_nil
      end
    end

    context "gate categories" do
      it "never returns :affirmative even when message embeds close to that centroid" do
        # :affirmative is at index 4 in EXAMPLES.keys — point the embedding there
        affirmative_index = Assistant::CategoryCentroids::EXAMPLES.keys.index(:affirmative)
        allow(Assistant::Embedder).to receive(:call).and_return(unit_vec(dim, affirmative_index))
        result            = described_class.classify("yes")
        expect(result).not_to eq(:affirmative)
      end

      it "never returns :negative even when message embeds close to that centroid" do
        negative_index = Assistant::CategoryCentroids::EXAMPLES.keys.index(:negative)
        allow(Assistant::Embedder).to receive(:call).and_return(unit_vec(dim, negative_index))
        result         = described_class.classify("no")
        expect(result).not_to eq(:negative)
      end
    end
  end
end
