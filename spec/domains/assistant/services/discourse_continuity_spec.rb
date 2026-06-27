# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::DiscourseContinuity do
  describe ".topic_shift? (decision logic)" do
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

    it "continues when the cue margin clearly leans :continuation" do
      stub_score(cue_margin: 0.10, topic_margin: -1.0)
      expect(described_class.topic_shift?("prev", "curr")).to be(false)
    end

    it "shifts when the cue margin clearly leans :new_request" do
      stub_score(cue_margin: -0.10, topic_margin: 1.0)
      expect(described_class.topic_shift?("prev", "curr")).to be(true)
    end

    context "ambiguous cue margin" do
      it "continues when topical overlap is high" do
        stub_score(cue_margin: 0.0, topic_margin: described_class::TOPIC_MARGIN + 0.01)
        expect(described_class.topic_shift?("prev", "curr")).to be(false)
      end

      it "shifts when topical overlap is low" do
        stub_score(cue_margin: 0.0, topic_margin: described_class::TOPIC_MARGIN - 0.01)
        expect(described_class.topic_shift?("prev", "curr")).to be(true)
      end
    end

    it "is not a shift when the current message is blank" do
      expect(described_class.topic_shift?("prev", "  ")).to be(false)
    end

    it "is a shift when there is no prior message" do
      expect(described_class.topic_shift?("", "report avg revenue")).to be(true)
    end

    it "safe-defaults to continue when the embedder fails" do
      allow(described_class).to receive(:score).and_raise(Assistant::Embedder::Error, "boom")
      expect(described_class.topic_shift?("prev", "curr")).to be(false)
    end
  end

  describe ".continuation?" do
    it "is the negation of .topic_shift?" do
      allow(described_class).to receive(:topic_shift?).and_return(true)
      expect(described_class.continuation?("prev", "curr")).to be(false)
    end
  end

  # Real informers embedder — gated behind RUN_EMBEDDER_TESTS (slow, offline).
  describe "canonical pairs (real embedder)", :embedder do
    let(:prev) { "report avg session duration for the past week" }

    it "treats an elliptical follow-up as a continuation" do
      expect(described_class.topic_shift?(prev, "compare from last week")).to be(false)
    end

    it "treats a self-contained new request as a topic shift" do
      expect(described_class.topic_shift?(prev, "report avg revenue")).to be(true)
    end
  end
end
