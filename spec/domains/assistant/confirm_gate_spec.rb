# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ConfirmGate do
  # Minimal 3D vectors for gate centroid stubs.
  # affirmative centroid points along [1,0,0]; negative along [0,0,1].
  let(:affirmative_centroid) { [1.0, 0.0, 0.0] }
  let(:negative_centroid)    { [0.0, 0.0, 1.0] }

  # Both centroids stubbed at top level — gate_match? compares both in every call.
  before do
    allow(Assistant::CategoryCentroids).to receive(:for).with(:affirmative).and_return(affirmative_centroid)
    allow(Assistant::CategoryCentroids).to receive(:for).with(:negative).and_return(negative_centroid)
  end

  # Returns a vector near the affirmative direction (delta vs negative ~+0.97 >> GATE_MARGIN)
  def near_affirmative = [0.97, 0.1, 0.0]
  # Returns a vector near the negative direction (delta vs affirmative ~+0.97 >> GATE_MARGIN)
  def near_negative    = [0.0, 0.1, 0.97]
  # Returns a vector orthogonal to both — delta ≈ 0, below GATE_MARGIN
  def orthogonal       = [0.0, 1.0, 0.0]

  describe ".affirmative?" do
    it "returns true for AFFIRMATIVE regex keywords without calling embedder" do
      expect(Assistant::Embedder).not_to receive(:call)
      expect(described_class.affirmative?("yes")).to be true
      expect(described_class.affirmative?("OK")).to be true
      expect(described_class.affirmative?("sige")).to be true
      expect(described_class.affirmative?("oo")).to be true
      expect(described_class.affirmative?("yes.")).to be true
    end

    it "returns true for natural language affirmative not in regex (centroid path)" do
      allow(Assistant::Embedder).to receive(:call).with("sounds good").and_return(near_affirmative)
      expect(described_class.affirmative?("sounds good")).to be true
    end

    it "returns false for mixed-intent message not in regex (centroid path)" do
      allow(Assistant::Embedder).to receive(:call).with("yes and queue Bob").and_return(orthogonal)
      expect(described_class.affirmative?("yes and queue Bob")).to be false
    end

    it "returns false for bare option digits without calling embedder" do
      expect(Assistant::Embedder).not_to receive(:call)
      expect(described_class.affirmative?("1")).to be false
      expect(described_class.affirmative?("(2)")).to be false
    end

    it "returns false for empty string without calling embedder" do
      expect(Assistant::Embedder).not_to receive(:call)
      expect(described_class.affirmative?("")).to be false
    end

    it "returns false when Embedder raises" do
      allow(Assistant::Embedder).to receive(:call).and_raise(Assistant::Embedder::Error)
      expect(described_class.affirmative?("sounds good")).to be false
    end

    it "returns false when message embeds closer to negative than affirmative" do
      allow(Assistant::Embedder).to receive(:call).with("forget about it").and_return(near_negative)
      expect(described_class.affirmative?("forget about it")).to be false
    end
  end

  describe ".negative?" do
    it "returns true for NEGATIVE regex keywords without calling embedder" do
      expect(Assistant::Embedder).not_to receive(:call)
      expect(described_class.negative?("no")).to be true
      expect(described_class.negative?("cancel")).to be true
      expect(described_class.negative?("hindi")).to be true
    end

    it "returns true for natural language negative not in regex (centroid path)" do
      allow(Assistant::Embedder).to receive(:call).with("never mind").and_return(near_negative)
      expect(described_class.negative?("never mind")).to be true
    end

    it "returns false for mixed-intent message not in regex (centroid path)" do
      allow(Assistant::Embedder).to receive(:call).with("no, create Jane instead").and_return(orthogonal)
      expect(described_class.negative?("no, create Jane instead")).to be false
    end

    it "returns false for bare option digits without calling embedder" do
      expect(Assistant::Embedder).not_to receive(:call)
      expect(described_class.negative?("1")).to be false
      expect(described_class.negative?("(2)")).to be false
    end

    it "returns false for empty string without calling embedder" do
      expect(Assistant::Embedder).not_to receive(:call)
      expect(described_class.negative?("")).to be false
    end

    it "returns false when Embedder raises" do
      allow(Assistant::Embedder).to receive(:call).and_raise(Assistant::Embedder::Error)
      expect(described_class.negative?("never mind")).to be false
    end

    it "returns false when message embeds closer to affirmative than negative" do
      allow(Assistant::Embedder).to receive(:call).with("sounds good").and_return(near_affirmative)
      expect(described_class.negative?("sounds good")).to be false
    end
  end

  describe ".reset?" do
    it "returns true for the exact keyword without calling embedder" do
      expect(Assistant::Embedder).not_to receive(:call)
      expect(described_class.reset?("reset")).to be true
    end

    it "ignores surrounding whitespace" do
      expect(described_class.reset?("  reset  ")).to be true
    end

    it "returns false when 'reset' is part of a longer message" do
      expect(described_class.reset?("reset the queue")).to be false
      expect(described_class.reset?("please reset")).to be false
    end

    it "is case-sensitive" do
      expect(described_class.reset?("Reset")).to be false
      expect(described_class.reset?("RESET")).to be false
    end

    it "returns false for empty string" do
      expect(described_class.reset?("")).to be false
    end
  end

  describe ".confirmation_request?" do
    it "matches 'Confirm? (yes/no)'" do
      expect(described_class.confirmation_request?("Confirm? (yes/no)")).to be true
    end
    it "matches 'shall I proceed?'" do
      expect(described_class.confirmation_request?("Shall I proceed?")).to be true
    end
    it "matches 'should I create...'" do
      expect(described_class.confirmation_request?("Should I create the customer?")).to be true
    end
    it "does not match 'Found John Smith.'" do
      expect(described_class.confirmation_request?("Found John Smith.")).to be false
    end
  end

  describe ".evaluate" do
    let(:chat_with_pending) do
      build_stubbed(
        :assistant_chat,
        ai_session: {"category" => "customer_ops", "awaiting" => "confirmation"}
      )
    end
    let(:chat_idle) { build_stubbed(:assistant_chat, ai_session: {}) }
    let(:previous_message) { nil }

    it "returns :open when pending exists AND user message matches AFFIRMATIVE regex" do
      expect(Assistant::Embedder).not_to receive(:call)
      expect(described_class.evaluate(chat_with_pending, "yes", previous_message)).to eq(:open)
    end

    it "returns :closed when pending exists but message embeds near neither centroid" do
      allow(Assistant::Embedder).to receive(:call).with("yes and queue Bob").and_return(orthogonal)
      expect(described_class.evaluate(chat_with_pending, "yes and queue Bob", previous_message)).to eq(:closed)
    end

    it "returns :closed when no pending action" do
      expect(described_class.evaluate(chat_idle, "yes", previous_message)).to eq(:closed)
    end

    it "returns :closed when message matches NEGATIVE regex" do
      expect(described_class.evaluate(chat_with_pending, "no", previous_message)).to eq(:closed)
    end
  end

  describe ".option_pick?" do
    it("matches '1'") { expect(described_class.option_pick?("1", nil)).to be true }
    it("matches '(2)'") { expect(described_class.option_pick?("(2)", nil)).to be true }
    it("matches '3.'") { expect(described_class.option_pick?("3.", nil)).to be true }
    it("does NOT match '1 queue alice'") { expect(described_class.option_pick?("1 queue alice", nil)).to be false }
    it("does NOT match '0'") { expect(described_class.option_pick?("0", nil)).to be false }
    it("does NOT match '12'") { expect(described_class.option_pick?("12", nil)).to be false }
  end

  describe ".option_pick" do
    it("returns the integer") { expect(described_class.option_pick("(2)")).to eq(2) }
    it("returns nil on miss") { expect(described_class.option_pick("yes")).to be_nil }
  end

  describe ".confirmation_request? with enumerated options" do
    it "matches '(1) Queue Alice (2) Queue any (3) Cancel'" do
      expect(described_class.confirmation_request?("(1) Queue Alice (2) Queue any (3) Cancel")).to be true
    end
  end

  describe ".evaluate with option pick" do
    let(:chat_with_pending) do
      build_stubbed(
        :assistant_chat,
        ai_session: {"category" => "session_ops", "awaiting" => "confirmation"}
      )
    end
    let(:chat_idle) { build_stubbed(:assistant_chat, ai_session: {}) }
    let(:previous_message) { nil }

    it "opens gate when message is a digit and pending exists" do
      expect(described_class.evaluate(chat_with_pending, "1", previous_message)).to eq(:open)
    end

    it "stays closed when digit but no pending" do
      expect(described_class.evaluate(chat_idle, "1", previous_message)).to eq(:closed)
    end
  end
end
