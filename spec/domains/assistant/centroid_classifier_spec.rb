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
      it "returns :multi" do
        # High similarity to both customer_ops (index 0) and session_ops (index 1)
        multi_vec = Array.new(dim, 0.05).tap do |v|
          v[0] = 0.85
          v[1] = 0.85
        end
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
  end
end
