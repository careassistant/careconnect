# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::InvoiceSummarizable do
  def paid_inbound(total_cents:, created_at:)
    create(:commerce_invoice, :paid, total_cents: total_cents, created_at: created_at)
  end

  describe "Commerce::Invoice.summary" do
    subject(:result) { Commerce::Invoice.summary(date: date) }

    let(:date) { Time.zone.today }

    context "today_revenue" do
      it "sums paid inbound invoices created today" do
        paid_inbound(total_cents: 50_000, created_at: date.beginning_of_day + 2.hours)
        paid_inbound(total_cents: 30_000, created_at: date.beginning_of_day + 4.hours)
        expect(result[:today_revenue]).to eq({ "cents" => 80_000, "currency_iso" => "PHP" })
      end

      it "excludes outbound invoices" do
        create(:commerce_invoice, :outbound, :paid, total_cents: 10_000, created_at: date.beginning_of_day)
        expect(result[:today_revenue]["cents"]).to eq(0)
      end

      it "excludes unpaid invoices" do
        create(:commerce_invoice, :issued, total_cents: 10_000, created_at: date.beginning_of_day)
        expect(result[:today_revenue]["cents"]).to eq(0)
      end
    end

    context "trailing_7day_avg" do
      it "averages revenue over the 7 days before today" do
        (1..7).each do |n|
          paid_inbound(total_cents: 10_000, created_at: (date - n.days).beginning_of_day + 1.hour)
        end
        expect(result[:trailing_7day_avg]["cents"]).to eq(10_000)
      end

      it "excludes today from the trailing average" do
        paid_inbound(total_cents: 999_999, created_at: date.beginning_of_day + 1.hour)
        (1..7).each do |n|
          paid_inbound(total_cents: 10_000, created_at: (date - n.days).beginning_of_day + 1.hour)
        end
        expect(result[:trailing_7day_avg]["cents"]).to eq(10_000)
      end
    end

    context "same_weekday_4week_avg" do
      it "averages revenue over the same weekday for 4 prior weeks" do
        (1..4).each do |n|
          paid_inbound(total_cents: 20_000, created_at: (date - n.weeks).beginning_of_day + 1.hour)
        end
        expect(result[:same_weekday_4week_avg]["cents"]).to eq(20_000)
      end

      it "excludes other weekdays from the same-weekday average" do
        paid_inbound(total_cents: 999_999, created_at: (date - 1.day).beginning_of_day + 1.hour)
        (1..4).each do |n|
          paid_inbound(total_cents: 20_000, created_at: (date - n.weeks).beginning_of_day + 1.hour)
        end
        expect(result[:same_weekday_4week_avg]["cents"]).to eq(20_000)
      end
    end

    context "delta percentages" do
      it "computes trailing_7day_delta_pct as (today - avg) / avg * 100 rounded to 1 decimal" do
        (1..7).each { |n| paid_inbound(total_cents: 10_000, created_at: (date - n.days).beginning_of_day + 1.hour) }
        paid_inbound(total_cents: 12_000, created_at: date.beginning_of_day + 1.hour)
        expect(result[:trailing_7day_delta_pct]).to eq(20.0)
      end

      it "returns nil for trailing_7day_delta_pct when comparison window is empty" do
        expect(result[:trailing_7day_delta_pct]).to be_nil
      end

      it "returns -100.0 when today is zero and trailing avg is positive" do
        (1..7).each { |n| paid_inbound(total_cents: 10_000, created_at: (date - n.days).beginning_of_day + 1.hour) }
        expect(result[:trailing_7day_delta_pct]).to eq(-100.0)
      end

      it "computes same_weekday_4week_delta_pct correctly" do
        (1..4).each { |n| paid_inbound(total_cents: 10_000, created_at: (date - n.weeks).beginning_of_day + 1.hour) }
        paid_inbound(total_cents: 15_000, created_at: date.beginning_of_day + 1.hour)
        expect(result[:same_weekday_4week_delta_pct]).to eq(50.0)
      end

      it "returns nil for same_weekday_4week_delta_pct when comparison window is empty" do
        expect(result[:same_weekday_4week_delta_pct]).to be_nil
      end
    end
  end
end
