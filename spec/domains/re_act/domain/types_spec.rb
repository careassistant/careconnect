# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Domain::Types do
  describe "NonBlank" do
    it "accepts a non-empty string" do
      expect(described_class::NonBlank["hello"]).to eq("hello")
    end

    it "rejects an empty string" do
      expect { described_class::NonBlank[""] }.to raise_error(Dry::Types::ConstraintError)
    end

    it "rejects nil" do
      expect { described_class::NonBlank[nil] }.to raise_error(Dry::Types::CoercionError)
    end
  end

  describe "Depth" do
    it "accepts zero" do
      expect(described_class::Depth[0]).to eq(0)
    end

    it "rejects negatives" do
      expect { described_class::Depth[-1] }.to raise_error(Dry::Types::ConstraintError)
    end
  end
end
