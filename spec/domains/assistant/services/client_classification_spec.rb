# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ClientClassification do
  let(:version) { Assistant::CategoryCentroids.version }

  def build(payload)
    described_class.from(payload)
  end

  describe "#category" do
    it "returns the symbol when version matches and category is a valid intent category" do
      result = build("version" => version, "category" => "session_ops")
      expect(result.category).to eq(:session_ops)
    end

    it "is nil when the version is stale" do
      result = build("version" => "deadbeef", "category" => "session_ops")
      expect(result.category).to be_nil
    end

    it "is nil when the category is not a recognised intent category" do
      result = build("version" => version, "category" => "out_of_scope")
      expect(result.category).to be_nil
    end

    it "is nil when the category is garbage" do
      result = build("version" => version, "category" => "rm -rf")
      expect(result.category).to be_nil
    end

    it "is nil when the payload is nil" do
      expect(build(nil).category).to be_nil
    end

    it "is nil when the payload omits a category (client was uncertain)" do
      result = build("version" => version)
      expect(result.category).to be_nil
    end
  end

  describe "#topic_shift" do
    it "returns the boolean when version matches and the key is a real boolean" do
      expect(build("version" => version, "topic_shift" => true).topic_shift).to be(true)
      expect(build("version" => version, "topic_shift" => false).topic_shift).to be(false)
    end

    it "is nil when the version is stale" do
      expect(build("version" => "deadbeef", "topic_shift" => true).topic_shift).to be_nil
    end

    it "is nil when topic_shift is absent" do
      expect(build("version" => version, "category" => "lookup").topic_shift).to be_nil
    end

    it "is nil when topic_shift is not a boolean" do
      expect(build("version" => version, "topic_shift" => "yes").topic_shift).to be_nil
    end
  end

  describe ".from" do
    it "tolerates a non-hash payload" do
      expect(build("not a hash").category).to be_nil
      expect(build("not a hash").topic_shift).to be_nil
    end
  end
end
