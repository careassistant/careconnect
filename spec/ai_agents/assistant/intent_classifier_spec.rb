# frozen_string_literal: true

require "rails_helper"

module Assistant
  RSpec.describe IntentClassifier do
    # Use simple 3-dimensional unit vectors to drive classification without
    # loading the real embedding model.
    let(:calendar_centroid) { [1.0, 0.0, 0.0] }
    let(:commerce_centroid) { [0.0, 1.0, 0.0] }
    let(:conversational_centroid) { [0.0, 0.0, 1.0] }

    before do
      allow(DomainCentroids).to receive(:for).with(:calendar).and_return(calendar_centroid)
      allow(DomainCentroids).to receive(:for).with(:commerce).and_return(commerce_centroid)
      allow(DomainCentroids).to receive(:for).with(:conversational).and_return(conversational_centroid)
    end

    describe ".classify" do
      subject(:result) { described_class.classify(message) }

      context "when message is clearly a calendar request" do
        let(:message) { "show waiting list" }

        before do
          # Strong similarity to calendar, weak to others
          allow(VectorEmbedding::Model).to receive(:embed).with(message).and_return([0.98, 0.1, 0.1])
        end

        it { is_expected.to be_confident }
        it { expect(result.domain).to eq(:calendar) }
        it { expect(result.score).to be > described_class::CONFIDENCE_THRESHOLD }
        it { expect(result.margin).to be > described_class::MARGIN_THRESHOLD }
      end

      context "when message is clearly a commerce request" do
        let(:message) { "finalize checkout" }

        before do
          allow(VectorEmbedding::Model).to receive(:embed).with(message).and_return([0.1, 0.98, 0.1])
        end

        it { is_expected.to be_confident }
        it { expect(result.domain).to eq(:commerce) }
      end

      context "when message is clearly a conversational request" do
        let(:message) { "hello" }

        before do
          allow(VectorEmbedding::Model).to receive(:embed).with(message).and_return([0.1, 0.1, 0.98])
        end

        it { is_expected.to be_confident }
        it { expect(result.domain).to eq(:conversational) }
      end

      context "when message is ambiguous between two domains (low margin)" do
        let(:message) { "start and checkout" }

        before do
          # Nearly equal similarity to calendar and commerce
          allow(VectorEmbedding::Model).to receive(:embed).with(message).and_return([0.72, 0.70, 0.1])
        end

        it { is_expected.not_to be_confident }
        it { expect(result.margin).to be < described_class::MARGIN_THRESHOLD }
      end

      context "when message has low confidence score" do
        let(:message) { "something unrelated" }

        before do
          # Equal similarity to all three unit-vector centroids → score ~0.577, margin 0.0
          allow(VectorEmbedding::Model).to receive(:embed).with(message).and_return([0.5, 0.5, 0.5])
        end

        it { is_expected.not_to be_confident }
        it { expect(result.score).to be < described_class::CONFIDENCE_THRESHOLD }
      end

      context "result struct fields" do
        let(:message) { "queue Maria" }

        before do
          allow(VectorEmbedding::Model).to receive(:embed).with(message).and_return([0.95, 0.05, 0.05])
        end

        it "returns a Result with domain, score, margin, and confident?" do
          expect(result.domain).to eq(:calendar)
          expect(result.score).to be_a(Float)
          expect(result.margin).to be_a(Float)
          expect(result.confident?).to be(true)
        end
      end
    end

    describe ".cosine_similarity" do
      it "returns 1.0 for identical unit vectors" do
        vec = [1.0, 0.0, 0.0]
        expect(described_class.cosine_similarity(vec, vec)).to be_within(0.0001).of(1.0)
      end

      it "returns 0.0 for orthogonal vectors" do
        expect(described_class.cosine_similarity([1.0, 0.0], [0.0, 1.0])).to be_within(0.0001).of(0.0)
      end

      it "returns -1.0 for opposite vectors" do
        expect(described_class.cosine_similarity([1.0, 0.0], [-1.0, 0.0])).to be_within(0.0001).of(-1.0)
      end

      it "returns 0.0 for a zero-magnitude vector" do
        expect(described_class.cosine_similarity([0.0, 0.0], [1.0, 0.0])).to eq(0.0)
      end
    end
  end

  RSpec.describe DomainCentroids do
    before do
      # Reset memoized centroids between examples
      described_module.instance_variable_set(:@centroids, nil)
      allow(VectorEmbedding::Model).to receive(:embed) do |text|
        # Return a deterministic 3-dim vector based on the text length
        len = text.length.to_f
        [len / 100, (len + 1) / 100, (len + 2) / 100]
      end
    end

    let(:described_module) { described_class }

    describe ".for" do
      it "returns a vector for :calendar" do
        expect(described_module.for(:calendar)).to be_an(Array)
      end

      it "returns a vector for :commerce" do
        expect(described_module.for(:commerce)).to be_an(Array)
      end

      it "returns a vector for :conversational" do
        expect(described_module.for(:conversational)).to be_an(Array)
      end

      it "returns an L2-normalized vector (magnitude ≈ 1.0)" do
        centroid  = described_module.for(:calendar)
        magnitude = Math.sqrt(centroid.sum { |v| v**2 })
        expect(magnitude).to be_within(0.0001).of(1.0)
      end

      it "memoizes — returns the same object on repeated calls" do
        first  = described_module.for(:calendar)
        second = described_module.for(:calendar)
        expect(first).to equal(second)
      end

      it "raises KeyError for unknown domain" do
        expect { described_module.for(:unknown) }.to raise_error(KeyError)
      end
    end

    describe ".preload!" do
      it "computes centroids for all eligible domains" do
        described_module.preload!
        DomainCentroids::DOMAIN_EXAMPLES.each_key do |domain|
          expect(described_module.centroids).to have_key(domain)
        end
      end
    end
  end
end
