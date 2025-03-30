# frozen_string_literal: true

require "rails_helper"

RSpec.describe VectorEmbedding, type: :model do
  with_model :TemporaryModel do
    table do |t|
      t.string :name
      t.string :description
      t.vector :embedding
    end

    model do
      include VectorEmbedding

      embedding_attributes :name, :description
    end
  end

  describe "#embedding_text" do
    let(:instance) { TemporaryModel.create(name: "Test Name", description: "Test Description") }

    it "sets the embedding before save" do
      expect(instance.embedding).to be_present
    end

    it "returns the correct embedding text" do
      expect(instance.embedding_text).to eq("Test Name\nTest Description")
    end
  end

  describe ".search_vector" do
    let!(:instance) { TemporaryModel.create(name: "Test Name", description: "Test Description") }

    it "searches vectors correctly" do
      # Assuming Model.embed returns a mock embedding for testing
      # allow(VectorEmbedding::Model).to receive(:embed).and_return([0.1, 0.2, 0.3])
      expect(TemporaryModel.browse.search_vector("test")).to include(instance)
    end
  end
end
