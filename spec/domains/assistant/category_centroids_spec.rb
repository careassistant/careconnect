# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::CategoryCentroids do
  describe "EXAMPLES" do
    it "defines examples for all ten centroid categories" do
      expect(described_class::EXAMPLES.keys).to contain_exactly(
        :customer_ops, :session_ops, :analytics, :lookup, :attendance_ops, :meta, :affirmative, :negative,
        :continuation, :new_request
      )
    end

    it "has at least 5 examples per category" do
      described_class::EXAMPLES.each do |category, examples|
        expect(examples.size).to be >= 5, "#{category} needs at least 5 examples"
      end
    end

    it "includes platform-concept phrasings in :meta examples" do
      expect(described_class::EXAMPLES[:meta]).to include(
        "what are the types of customer"
      )
    end

    it "includes single-entity lookup phrasings in :lookup examples" do
      expect(described_class::EXAMPLES[:lookup]).to include("find Bob")
    end
  end

  describe ".for" do
    before do
      # Stub Embedder so the spec does not require the local ML model
      allow(Assistant::Embedder).to receive(:call) do |text|
        # Deterministic fake vector based on text hash
        seed = text.hash.abs
        Array.new(10) { |i| ((seed + i) % 100) / 100.0 }
      end
    end

    after { described_class.instance_variable_set(:@centroids, nil) }

    it "returns an array (centroid vector) for a known category" do
      centroid = described_class.for(:customer_ops)
      expect(centroid).to be_an(Array)
      expect(centroid).not_to be_empty
    end

    it "returns a unit vector (normalized centroid)" do
      centroid  = described_class.for(:customer_ops)
      magnitude = Math.sqrt(centroid.sum { |v| v**2 })
      expect(magnitude).to be_within(0.001).of(1.0)
    end

    it "memoizes — returns the same object on repeated calls" do
      described_class.instance_variable_set(:@centroids, nil)
      first  = described_class.for(:analytics)
      second = described_class.for(:analytics)
      expect(first).to equal(second)
    end
  end

  describe ".preload!" do
    before do
      allow(Assistant::Embedder).to receive(:call) do |text|
        seed = text.hash.abs
        Array.new(10) { |i| ((seed + i) % 100) / 100.0 }
      end
    end

    after do
      described_class.instance_variable_set(:@centroids, nil)
      described_class.instance_variable_set(:@example_embeddings_cache, nil)
    end

    it "populates all category centroids" do
      described_class.instance_variable_set(:@centroids, nil)
      described_class.preload!
      expect(described_class.centroids.keys).to contain_exactly(
        :customer_ops, :session_ops, :analytics, :lookup, :attendance_ops, :meta, :affirmative, :negative,
        :continuation, :new_request
      )
    end

    it "also warms the example embeddings cache for all categories" do
      described_class.instance_variable_set(:@example_embeddings_cache, nil)
      described_class.preload!
      expect(described_class.example_embeddings_cache.keys).to contain_exactly(
        :customer_ops, :session_ops, :analytics, :lookup, :attendance_ops, :meta, :affirmative, :negative,
        :continuation, :new_request
      )
    end
  end

  describe ".example_embeddings" do
    before do
      allow(Assistant::Embedder).to receive(:call) do |text|
        seed = text.hash.abs
        Array.new(10) { |i| ((seed + i) % 100) / 100.0 }
      end
    end

    after { described_class.instance_variable_set(:@example_embeddings_cache, nil) }

    it "returns one normalized vector per example" do
      embeddings = described_class.example_embeddings(:lookup)
      expect(embeddings.size).to eq(described_class::EXAMPLES.fetch(:lookup).size)
      embeddings.each do |vec|
        magnitude = Math.sqrt(vec.sum { |v| v**2 })
        expect(magnitude).to be_within(0.001).of(1.0)
      end
    end

    it "memoizes — returns the same object on repeated calls" do
      described_class.instance_variable_set(:@example_embeddings_cache, nil)
      first  = described_class.example_embeddings(:analytics)
      second = described_class.example_embeddings(:analytics)
      expect(first).to equal(second)
    end
  end

  describe ".normalize" do
    it "returns the vector unchanged when magnitude is zero" do
      zero_vec = [0.0, 0.0, 0.0]
      expect(described_class.normalize(zero_vec)).to eq(zero_vec)
    end

    it "returns a unit vector for a normal vector" do
      vec       = [3.0, 4.0]
      result    = described_class.normalize(vec)
      magnitude = Math.sqrt(result.sum { |v| v**2 })
      expect(magnitude).to be_within(0.0001).of(1.0)
    end
  end
end
