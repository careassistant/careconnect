# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ConfirmGate do
  describe ".option_pick?" do
    context "with an empty options array" do
      it "matches a bare digit via the legacy regex" do
        expect(described_class.option_pick?("1", [])).to be true
        expect(described_class.option_pick?(" 2 ", [])).to be true
        expect(described_class.option_pick?("(3)", [])).to be true
      end

      it "does not match non-digit text" do
        expect(described_class.option_pick?("donnie", [])).to be false
        expect(described_class.option_pick?("hello", [])).to be false
      end
    end

    context "with a populated options array" do
      let(:options) do
        [
          {"label" => "Donnie Greenfelder (PXX48)", "value" => "1"},
          {"label" => "Peggy Fadel (PY3ZE)", "value" => "2"},
          {"label" => "Cancel", "value" => "3"}
        ]
      end

      it "matches exactly on a value via the fast path (no embedder call)" do
        expect(Assistant::Embedder).not_to receive(:call)

        expect(described_class.option_pick?("1", options)).to be true
        expect(described_class.option_pick?(" 2 ", options)).to be true
      end

      it "returns false for an out-of-range bare digit (strict — no legacy regex when options non-empty)" do
        allow(Assistant::Embedder).to receive(:call).and_return([1.0, 0.0, 0.0])
        allow(Assistant::Embedder).to receive(:call).with("Donnie Greenfelder (PXX48)").and_return([0.0, 1.0, 0.0])
        allow(Assistant::Embedder).to receive(:call).with("Peggy Fadel (PY3ZE)").and_return([0.0, 0.0, 1.0])
        allow(Assistant::Embedder).to receive(:call).with("Cancel").and_return([0.0, 1.0, 1.0])

        expect(described_class.option_pick?("5", options)).to be false
      end

      it "matches when message embedding is cosine-similar (>= 0.7) to a label" do
        allow(Assistant::Embedder).to receive(:call).with("donnie").and_return([1.0, 0.0])
        allow(Assistant::Embedder).to receive(:call).with("Donnie Greenfelder (PXX48)").and_return([0.9, 0.1])
        allow(Assistant::Embedder).to receive(:call).with("Peggy Fadel (PY3ZE)").and_return([0.1, 0.9])
        allow(Assistant::Embedder).to receive(:call).with("Cancel").and_return([0.0, 1.0])

        expect(described_class.option_pick?("donnie", options)).to be true
      end

      it "returns false when no label is similar enough (below 0.7)" do
        allow(Assistant::Embedder).to receive(:call).with("xyz").and_return([1.0, 0.0])
        allow(Assistant::Embedder).to receive(:call).with("Donnie Greenfelder (PXX48)").and_return([0.0, 1.0])
        allow(Assistant::Embedder).to receive(:call).with("Peggy Fadel (PY3ZE)").and_return([0.0, 1.0])
        allow(Assistant::Embedder).to receive(:call).with("Cancel").and_return([0.0, 1.0])

        expect(described_class.option_pick?("xyz", options)).to be false
      end

      it "raises Assistant::Embedder::Error when the embedder fails" do
        allow(Assistant::Embedder).to receive(:call).and_raise(Assistant::Embedder::Error, "model down")

        expect do
          described_class.option_pick?("donnie", options)
        end.to raise_error(Assistant::Embedder::Error, /model down/)
      end

      it "tolerates symbol-keyed option hashes" do
        sym_options = [{label: "Donnie Greenfelder (PXX48)", value: "1"}]

        expect(Assistant::Embedder).not_to receive(:call)
        expect(described_class.option_pick?("1", sym_options)).to be true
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
