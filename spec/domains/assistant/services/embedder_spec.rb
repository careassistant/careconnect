# frozen_string_literal: true

require "rails_helper"

# Real model inference is slow + CPU-heavy. Opt-in via the :embedder tag.
# Run with: RUN_EMBEDDER_TESTS=1 bundle exec rspec spec/domains/assistant/services/assistant/embedder_spec.rb
RSpec.describe Assistant::Embedder, :embedder do
  describe ".call" do
    it "returns a numeric float vector" do
      vec = described_class.call("queue Donnie")

      expect(vec).to be_an(Array)
      expect(vec).not_to be_empty
      expect(vec.first).to be_a(Float)
    end

    it "produces a higher cosine similarity for semantically related text than unrelated text" do
      donnie      = described_class.call("Donnie")
      donnie_full = described_class.call("Donnie Greenfelder (PXX48)")
      unrelated   = described_class.call("cancel the order")

      related_sim   = Assistant::ConfirmGate.send(:cosine, donnie, donnie_full)
      unrelated_sim = Assistant::ConfirmGate.send(:cosine, donnie, unrelated)

      expect(related_sim).to be > 0.5
      expect(related_sim).to be > unrelated_sim
    end

    it "wraps underlying errors in Assistant::Embedder::Error" do
      allow(VectorEmbedding::Model).to receive(:embed).and_raise(RuntimeError, "model offline")

      expect do
        described_class.call("anything")
      end.to raise_error(Assistant::Embedder::Error, /model offline/)
    end
  end
end
