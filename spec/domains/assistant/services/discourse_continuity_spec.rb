# frozen_string_literal: true

require "rails_helper"

# Detector for whether the latest message *continues* the prior turn's subject
# or *shifts* topic — embedding-only, no LLM. See
# docs/assistant/discourse_continuity.md for the full design.
#
# Two layers of tests:
#   1. Decision-logic (fast, always run): `score` is stubbed so we drive each of
#      the three decision zones + guard rails directly, with no embedder.
#   2. Real-embedder (slow, offline, RUN_EMBEDDER_TESTS): the actual margins are
#      computed by intfloat/multilingual-e5-large to prove the thresholds hold.
RSpec.describe Assistant::DiscourseContinuity do
  describe ".topic_shift? (decision logic)" do
    # Build a Score with only the two fields the decision reads; the *_sim
    # fields are diagnostics, irrelevant to the branch under test.
    def stub_score(cue_margin:, topic_margin:)
      score = described_class::Score.new(
        cue_margin: cue_margin,
        topic_margin: topic_margin,
        cont_sim: 0.0,
        new_sim: 0.0,
        topic_sim: 0.0
      )
      allow(described_class).to receive(:score).and_return(score)
    end

    # Zone 1 — cue_margin >= CUE_MARGIN_HIGH (+0.02). The message is shaped like
    # an elliptical follow-up (near the :continuation centroid, far from
    # :new_request). topic_margin is set to a hostile -1.0 to prove it is NOT
    # consulted once the cue is decisive.
    it "continues when the cue margin clearly leans :continuation" do
      stub_score(cue_margin: 0.10, topic_margin: -1.0)
      expect(described_class.topic_shift?("prev", "curr")).to be(false)
    end

    # Zone 2 — cue_margin <= CUE_MARGIN_LOW (-0.02). The message is self-contained
    # (near :new_request). topic_margin is a deliberately high +1.0 to prove a
    # strong topical overlap CANNOT rescue a clearly self-contained new request.
    it "shifts when the cue margin clearly leans :new_request" do
      stub_score(cue_margin: -0.10, topic_margin: 1.0)
      expect(described_class.topic_shift?("prev", "curr")).to be(true)
    end

    # Zone 3 — the ambiguous band (-0.02 < cue_margin < +0.02), where discourse
    # shape is uninformative and the decision defers to topic_margin. This is
    # also the bucket every "matches neither centroid" message falls into. We pin
    # cue_margin at exactly 0.0 and nudge topic_margin either side of the
    # TOPIC_MARGIN (0.05) boundary.
    context "ambiguous cue margin" do
      it "continues when topical overlap is high" do
        # topic_margin just ABOVE the threshold → still related to the prior turn.
        stub_score(cue_margin: 0.0, topic_margin: described_class::TOPIC_MARGIN + 0.01)
        expect(described_class.topic_shift?("prev", "curr")).to be(false)
      end

      it "shifts when topical overlap is low" do
        # topic_margin just BELOW the threshold → not related enough → new topic.
        stub_score(cue_margin: 0.0, topic_margin: described_class::TOPIC_MARGIN - 0.01)
        expect(described_class.topic_shift?("prev", "curr")).to be(true)
      end
    end

    # Guard rail: a blank/whitespace current message has nothing to compare, so
    # it is never treated as a shift (and `score`/the embedder is never reached).
    it "is not a shift when the current message is blank" do
      expect(described_class.topic_shift?("prev", "  ")).to be(false)
    end

    # Guard rail: with no prior turn there is no context to continue, so any
    # first message is by definition a fresh topic.
    it "is a shift when there is no prior message" do
      expect(described_class.topic_shift?("", "report avg revenue")).to be(true)
    end

    # Resilience: a transient embedding failure must NOT silently drop the user's
    # context, so the safe default is "continue" (false), not "shift".
    it "safe-defaults to continue when the embedder fails" do
      allow(described_class).to receive(:score).and_raise(Assistant::Embedder::Error, "boom")
      expect(described_class.topic_shift?("prev", "curr")).to be(false)
    end
  end

  describe ".continuation?" do
    # Pure inverse — guards against the two drifting apart.
    it "is the negation of .topic_shift?" do
      allow(described_class).to receive(:topic_shift?).and_return(true)
      expect(described_class.continuation?("prev", "curr")).to be(false)
    end
  end

  # response_to? end-to-end through Assistant::ResponseGate + the local reranker
  # (no mocks). Gated behind RUN_RERANKER_TESTS (loads jina-v2-base-multilingual).
  describe ".response_to? (real reranker)", :reranker do
    context "with a bounded prompt (options)" do
      it "treats an option pick as a response" do
        expect(described_class.response_to?("Alice", options: %w[Alice Bob])).to be(true)
      end

      it "treats an off-topic reply as a shift" do
        expect(described_class.response_to?("how is revenue today", options: %w[Alice Bob])).to be(false)
      end
    end

    context "with an open-ended prompt (frame + prior user message)" do
      let(:anchor) do
        {frame_anchor: "Bob order: add or change services and products", prior_user_message: "queue Bob for a haircut"}
      end

      it "treats a task continuation as a response" do
        expect(described_class.response_to?("also a beard trim", **anchor)).to be(true)
      end

      it "treats a task switch as a shift" do
        expect(described_class.response_to?("report today revenue", **anchor)).to be(false)
      end

      it "treats a catalog item as a response (pre-gate)" do
        expect(described_class.response_to?("add a shampoo", **anchor, catalog: ["shampoo"])).to be(true)
      end
    end
  end

  # Real informers embedder — gated behind RUN_EMBEDDER_TESTS (slow, offline).
  # These assert the *calibration* holds: the constants were tuned against this
  # exact model, so each case below documents the measured margins it relies on.
  describe "canonical pairs (real embedder)", :embedder do
    let(:prev) { "report avg session duration for the past week" }

    # Elliptical follow-up: shares almost no tokens with `prev` (so naive cosine
    # would wrongly call it unrelated) but is strongly shaped like a refinement.
    # Measured: cont_sim≈0.933, new_sim≈0.910 → cue_margin≈+0.023 (clears
    # CUE_MARGIN_HIGH) → continuation. This is the case that breaks plain cosine.
    it "treats an elliptical follow-up as a continuation" do
      expect(described_class.topic_shift?(prev, "compare from last week")).to be(false)
    end

    # Self-contained new request that reuses the "report avg …" template, so it
    # is topically *similar* to `prev` (naive cosine would wrongly continue it).
    # Measured: cont_sim≈0.876, new_sim≈0.899 → cue_margin≈-0.023 (trips
    # CUE_MARGIN_LOW) → shift. The mirror image of the case above.
    it "treats a self-contained new request as a topic shift" do
      expect(described_class.topic_shift?(prev, "report avg revenue")).to be(true)
    end

    # A message that matches *neither* centroid is not a special case: every
    # message gets a cosine to BOTH centroids, so "not in the array" simply means
    # cue_margin lands ~0 (equidistant) and the decision falls through to
    # topic_margin. Measured here: cont_sim≈0.877, new_sim≈0.878 →
    # cue_margin≈-0.001 (ambiguous), topic_margin≈-0.102 (no overlap with `prev`)
    # → shift. The desired default for an out-of-distribution message.
    it "defaults an unrelated off-topic message to a topic shift" do
      expect(described_class.topic_shift?(prev, "the weather is nice today")).to be(true)
    end

    # Out-of-distribution but loosely on-subject ("duration"): still equidistant
    # from both centroids (cue_margin≈-0.004) and, because e5 inflates the
    # baseline, topic_margin≈-0.028 stays below TOPIC_MARGIN → shift. Documents
    # that loose word overlap alone is NOT enough to count as a continuation.
    it "still shifts when the message is out-of-distribution for both centroids" do
      expect(described_class.topic_shift?(prev, "duration trends")).to be(true)
    end
  end
end
