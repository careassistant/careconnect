# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::CountNewCustomersToday do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    it "returns today: 0, seven_day_avg: 0.0, delta_pct: 0.0 when nothing exists" do
      result = described_class.new.execute
      expect(result[:today]).to eq(0)
      expect(result[:seven_day_avg]).to eq(0.0)
      expect(result[:delta_pct]).to eq(0.0)
    end

    it "computes today vs 7-day rolling average" do
      # 14 customers spread across 7 days (=2/day avg)
      14.times do |i|
        c = create(:customer_record, :fixed_code, name: "Past Customer #{i}")
        c.update_columns(created_at: ((i / 2) + 1).days.ago)
      end
      # 5 today
      5.times { |i| create(:customer_record, :fixed_code, name: "Today #{i}") }

      result = described_class.new.execute
      expect(result[:today]).to eq(5)
      expect(result[:seven_day_avg]).to eq(2.0)
      expect(result[:delta_pct]).to eq(150.0)
    end

    it "returns delta_pct: 0.0 when 7-day average is zero (divide-by-zero guard)" do
      create(:customer_record, name: "Solo Today")
      result = described_class.new.execute
      expect(result[:today]).to eq(1)
      expect(result[:seven_day_avg]).to eq(0.0)
      expect(result[:delta_pct]).to eq(0.0)
    end

    it "rounds seven_day_avg to 1 decimal" do
      # 4 customers in past 7 days = 0.5714... → 0.6
      4.times do |i|
        c = create(:customer_record, :fixed_code, name: "Past #{i}")
        c.update_columns(created_at: 2.days.ago)
      end
      result = described_class.new.execute
      expect(result[:seven_day_avg]).to eq(0.6)
    end

    it "does NOT count customers older than 8 days in baseline" do
      c      = create(:customer_record, name: "Ancient")
      c.update_columns(created_at: 10.days.ago)
      result = described_class.new.execute
      expect(result[:seven_day_avg]).to eq(0.0)
    end
  end
end
