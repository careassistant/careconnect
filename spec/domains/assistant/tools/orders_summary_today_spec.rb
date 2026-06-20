# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::OrdersSummaryToday do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    it "returns zeros when no orders today" do
      result = described_class.new.execute
      expect(result[:count]).to eq(0)
      expect(result[:completed]).to eq(0)
      expect(result[:revenue_cents]).to eq(0)
      expect(result[:currency]).to be_present
    end

    it "includes an ISO-8601 recorded_at timestamp" do
      result = described_class.new.execute
      expect(result[:recorded_at]).to be_present
      expect { Time.iso8601(result[:recorded_at]) }.not_to raise_error
    end

    it "counts orders + completed + revenue" do
      create(:commerce_order).update_columns(status: "completed", total_cents: 50_00)
      create(:commerce_order).update_columns(status: "completed", total_cents: 75_00)
      create(:commerce_order).update_columns(status: "in_progress", total_cents: 30_00)

      result = described_class.new.execute
      expect(result[:count]).to eq(3)
      expect(result[:completed]).to eq(2)
      expect(result[:revenue_cents]).to eq(125_00)
    end

    it "does NOT count :in_progress in revenue (only :completed sums total_cents)" do
      create(:commerce_order).update_columns(status: "in_progress", total_cents: 50_00)

      result = described_class.new.execute
      expect(result[:completed]).to eq(0)
      expect(result[:revenue_cents]).to eq(0)
    end

    it "does NOT count yesterday's orders" do
      order = create(:commerce_order)
      order.update_columns(status: "completed", total_cents: 100_00, created_at: 25.hours.ago)

      result = described_class.new.execute
      expect(result[:count]).to eq(0)
      expect(result[:revenue_cents]).to eq(0)
    end

    it "returns a money-formatted revenue string matching the currency" do
      create(:commerce_order).update_columns(status: "completed", total_cents: 125_00)

      result = described_class.new.execute
      expect(result[:revenue]).to eq(Money.new(125_00, result[:currency]).format)
      expect(result[:revenue]).to include("125")
    end

    it "formats zero revenue when there are no completed orders" do
      result = described_class.new.execute
      expect(result[:revenue]).to eq(Money.new(0, result[:currency]).format)
    end
  end
end
