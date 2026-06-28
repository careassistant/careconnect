# frozen_string_literal: true

require "rails_helper"

# Decides response-vs-topic-shift via the Assistant::Reranker cross-encoder.
# See docs/assistant/answer_vs_shift_investigation.md.
#
# Two layers:
#   1. Decision logic (fast, always run): Reranker.rank is stubbed so we drive
#      the sentinel/margin branches + guards directly, no model load.
#   2. Real reranker (slow, RUN_RERANKER_TESTS): loads jina-v2 and asserts the
#      canonical bounded/open-ended cases actually separate.
RSpec.describe Assistant::ResponseGate do
  # Build a ranked result in the shape Reranker.rank returns.
  def ranked(*text_score_pairs)
    text_score_pairs
      .each_with_index
      .map { |(text, score), i| {doc_id: i, score: score, text: text} }
      .sort_by { |r| -r[:score] }
  end

  let(:sentinel) { described_class::SENTINEL }

  describe ".response_to_options? (decision logic)" do
    it "is a response when an option ranks above the sentinel by the margin" do
      allow(Assistant::Reranker).to receive(:rank).and_return(ranked(["1. Alice", 0.62], [sentinel, 0.01]))
      expect(described_class.response_to_options?("Alice", %w[Alice Bob])).to be(true)
    end

    it "is a shift when the sentinel wins" do
      allow(Assistant::Reranker).to receive(:rank).and_return(ranked(["1. Alice", 0.01], [sentinel, 0.40]))
      expect(described_class.response_to_options?("how is revenue today", %w[Alice Bob])).to be(false)
    end

    it "is a shift when the lead over the sentinel is below the margin" do
      allow(Assistant::Reranker).to receive(:rank).and_return(ranked(["1. Alice", 0.20], [sentinel, 0.19]))
      expect(described_class.response_to_options?("borderline", %w[Alice Bob])).to be(false)
    end

    it "numbers the option labels before ranking" do
      expect(Assistant::Reranker).to receive(:rank)
        .with("Alice", ["1. Alice", "2. Bob", sentinel])
        .and_return(ranked(["1. Alice", 0.62], [sentinel, 0.01]))
      described_class.response_to_options?("Alice", %w[Alice Bob])
    end

    it "safe-defaults to a response when the reranker fails" do
      allow(Assistant::Reranker).to receive(:rank).and_raise(Assistant::Reranker::Error, "boom")
      expect(described_class.response_to_options?("Alice", %w[Alice Bob])).to be(true)
    end
  end

  describe ".response_to_prompt? (decision logic)" do
    let(:opts) { {frame_anchor: "Maria order: add or change services and products", prior_user_message: "register customer Maria"} }

    it "is not a response when the reply is blank" do
      expect(described_class.response_to_prompt?("  ", **opts)).to be(false)
    end

    it "is a response on a catalog hit without calling the reranker" do
      expect(Assistant::Reranker).not_to receive(:rank)
      expect(described_class.response_to_prompt?("add a shampoo", **opts, catalog: ["shampoo"])).to be(true)
    end

    it "resolves pronouns before ranking" do
      expect(Assistant::Reranker).to receive(:rank)
        .with("queue Maria for Alice", array_including("Maria order: add or change services and products"))
        .and_return(ranked(["register customer Maria", 0.30], [sentinel, 0.01]))
      described_class.response_to_prompt?("queue her for Alice", **opts, entities: {"her" => "Maria"})
    end

    it "ranks against the frame anchor and prior user message plus the sentinel" do
      expect(Assistant::Reranker).to receive(:rank)
        .with("also a beard trim", [opts[:frame_anchor], opts[:prior_user_message], sentinel])
        .and_return(ranked(["Maria order: add or change services and products", 0.20], [sentinel, 0.05]))
      expect(described_class.response_to_prompt?("also a beard trim", **opts)).to be(true)
    end

    it "is a shift when the sentinel wins" do
      allow(Assistant::Reranker).to receive(:rank).and_return(ranked([opts[:prior_user_message], 0.02], [sentinel, 0.30]))
      expect(described_class.response_to_prompt?("report today revenue", **opts)).to be(false)
    end

    it "safe-defaults to a response when the reranker fails" do
      allow(Assistant::Reranker).to receive(:rank).and_raise(Assistant::Reranker::Error, "boom")
      expect(described_class.response_to_prompt?("anything", **opts)).to be(true)
    end
  end

  describe "real reranker", :reranker do
    it "treats an option pick as a response and an off-topic query as a shift" do
      expect(described_class.response_to_options?("Alice", %w[Alice Bob])).to be(true)
      expect(described_class.response_to_options?("how is revenue today", %w[Alice Bob])).to be(false)
    end

    it "treats a task continuation as a response and a task switch as a shift" do
      anchor = {frame_anchor: "Bob order: add or change services and products", prior_user_message: "queue Bob for a haircut"}
      expect(described_class.response_to_prompt?("also a beard trim", **anchor)).to be(true)
      expect(described_class.response_to_prompt?("report today revenue", **anchor)).to be(false)
    end
  end
end
