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

    context "when message embedding is close to two centroids simultaneously", :embedder do
      before { allow(Assistant::CategoryCentroids).to receive(:for).and_call_original }

      it "returns :multi for a message that genuinely spans two categories" do
        expect(described_class.classify("register new customer and start a session")).to eq(:multi)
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

    context "analytics queries that mention 'services' (real embedder)", :embedder do
      before { allow(Assistant::CategoryCentroids).to receive(:for).and_call_original }

      {
        "top services by revenue this week" => :analytics,
        "top services by revenue"           => :analytics,
        "revenue by service"                => :analytics,
        "services ranking by revenue"       => :analytics
      }.each do |message, expected|
        it "classifies #{message.inspect} as :#{expected}" do
          expect(described_class.classify(message)).to eq(expected)
        end
      end
    end

    # Session-metric and chart/graph phrasings are read-only analytics, but the
    # word "session" pulls hard toward :session_ops (start/finish/queue). Without
    # analytics anchors for these phrasings the two centroids tie, and the tie is
    # reported as :multi — which the orchestrator routes to the WRITE lane. These
    # must resolve to :analytics so they reach the read-only DeskAgent.
    context "session-metric and chart phrasings (real embedder)", :embedder do
      before { allow(Assistant::CategoryCentroids).to receive(:for).and_call_original }

      {
        "chart bob's avg session duration for this week" => :analytics,
        "bob's average session duration this week" => :analytics,
        "average session duration this week" => :analytics,
        "sessions per day this week" => :analytics,
        "chart revenue by day this week" => :analytics
      }.each do |message, expected|
        it "classifies #{message.inspect} as :#{expected}" do
          expect(described_class.classify(message)).to eq(expected)
        end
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
