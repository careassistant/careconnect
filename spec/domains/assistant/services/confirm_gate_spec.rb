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
      expect(described_class.affirmative?("sige")).to be true
    end

    it "returns true for natural language affirmative not in regex (centroid path)" do
      allow(Assistant::Embedder).to receive(:call).with("sounds good").and_return(near_affirmative)
      expect(described_class.affirmative?("sounds good")).to be true
    end

    it "returns true for natural language affirmative (alright, let's do it)" do
      allow(Assistant::Embedder).to receive(:call).with("alright, let's do it").and_return(near_affirmative)
      expect(described_class.affirmative?("alright, let's do it")).to be true
    end

    it "returns false for mixed-intent message (centroid delta near zero)" do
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

    it "returns false when centroid delta favors negative" do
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

    it "returns true for natural language negative (forget it)" do
      allow(Assistant::Embedder).to receive(:call).with("forget it").and_return(near_negative)
      expect(described_class.negative?("forget it")).to be true
    end

    it "returns false for mixed-intent message (centroid delta near zero)" do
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

    it "returns false when centroid delta favors affirmative" do
      allow(Assistant::Embedder).to receive(:call).with("sounds good").and_return(near_affirmative)
      expect(described_class.negative?("sounds good")).to be false
    end
  end

  describe ".option_pick?" do
    context "when previous_message is nil (no pending dispatch)" do
      it "matches a bare digit via the legacy regex" do
        expect(described_class.option_pick?("1", nil)).to be true
        expect(described_class.option_pick?(" 2 ", nil)).to be true
        expect(described_class.option_pick?("(3)", nil)).to be true
      end

      it "does not match non-digit text" do
        expect(described_class.option_pick?("donnie", nil)).to be false
        expect(described_class.option_pick?("hello", nil)).to be false
      end
    end

    context "when previous_message has options" do
      let(:options) do
        [
          {"label" => "Donnie Greenfelder (PXX48)", "value" => "1"},
          {"label" => "Peggy Fadel (PY3ZE)",        "value" => "2"},
          {"label" => "Cancel",                      "value" => "3"}
        ]
      end
      let(:previous_message) { double("message", options: options, present?: true) }

      it "matches exactly on a value via the fast path (no embedder call)" do
        expect(Assistant::Embedder).not_to receive(:call)

        expect(described_class.option_pick?("1", previous_message)).to be true
        expect(described_class.option_pick?(" 2 ", previous_message)).to be true
      end

      it "returns false for an out-of-range bare digit (strict — no legacy regex when options present)" do
        allow(Assistant::Embedder).to receive(:call).with("5").and_return([1.0, 0.0, 0.0])
        allow(Assistant::Embedder).to receive(:call).with("Donnie Greenfelder (PXX48)").and_return([0.0, 1.0, 0.0])
        allow(Assistant::Embedder).to receive(:call).with("Peggy Fadel (PY3ZE)").and_return([0.0, 0.0, 1.0])
        allow(Assistant::Embedder).to receive(:call).with("Cancel").and_return([0.0, 1.0, 1.0])

        expect(described_class.option_pick?("5", previous_message)).to be false
      end

      it "matches when message embedding is cosine-similar (>= 0.7) to a label" do
        allow(Assistant::Embedder).to receive(:call).with("donnie").and_return([1.0, 0.0])
        allow(Assistant::Embedder).to receive(:call).with("Donnie Greenfelder (PXX48)").and_return([0.9, 0.1])
        allow(Assistant::Embedder).to receive(:call).with("Peggy Fadel (PY3ZE)").and_return([0.1, 0.9])
        allow(Assistant::Embedder).to receive(:call).with("Cancel").and_return([0.0, 1.0])

        expect(described_class.option_pick?("donnie", previous_message)).to be true
      end

      it "returns false when no label is similar enough (below 0.7)" do
        allow(Assistant::Embedder).to receive(:call).with("xyz").and_return([1.0, 0.0])
        allow(Assistant::Embedder).to receive(:call).with("Donnie Greenfelder (PXX48)").and_return([0.0, 1.0])
        allow(Assistant::Embedder).to receive(:call).with("Peggy Fadel (PY3ZE)").and_return([0.0, 1.0])
        allow(Assistant::Embedder).to receive(:call).with("Cancel").and_return([0.0, 1.0])

        expect(described_class.option_pick?("xyz", previous_message)).to be false
      end

      it "raises Assistant::Embedder::Error when the embedder fails" do
        allow(Assistant::Embedder).to receive(:call).and_raise(Assistant::Embedder::Error, "model down")

        expect do
          described_class.option_pick?("donnie", previous_message)
        end.to raise_error(Assistant::Embedder::Error, /model down/)
      end

      it "tolerates symbol-keyed option hashes" do
        sym_previous = double("message", options: [{label: "Donnie Greenfelder (PXX48)", value: "1"}], present?: true)

        expect(Assistant::Embedder).not_to receive(:call)
        expect(described_class.option_pick?("1", sym_previous)).to be true
      end
    end
  end

  describe ".cosine (private)" do
    it "returns 1.0 for identical vectors" do
      expect(described_class.send(:cosine, [1.0, 0.0], [1.0, 0.0])).to eq(1.0)
    end

    it "returns 0.0 for orthogonal vectors" do
      expect(described_class.send(:cosine, [1.0, 0.0], [0.0, 1.0])).to eq(0.0)
    end

    it "returns -1.0 for opposite vectors" do
      expect(described_class.send(:cosine, [1.0, 0.0], [-1.0, 0.0])).to eq(-1.0)
    end

    it "returns 0.0 for zero vectors" do
      expect(described_class.send(:cosine, [0.0, 0.0], [1.0, 1.0])).to eq(0.0)
    end

    it "returns 0.0 for mismatched dimensions" do
      expect(described_class.send(:cosine, [1.0, 0.0], [1.0, 0.0, 0.0])).to eq(0.0)
    end

    it "returns 0.0 for nil or empty inputs" do
      expect(described_class.send(:cosine, nil, [1.0])).to eq(0.0)
      expect(described_class.send(:cosine, [1.0], nil)).to eq(0.0)
      expect(described_class.send(:cosine, [], [1.0])).to eq(0.0)
    end
  end
end
