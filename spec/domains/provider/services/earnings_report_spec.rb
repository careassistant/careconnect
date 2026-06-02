# frozen_string_literal: true

require "rails_helper"

RSpec.describe Provider::EarningsReport do
  let(:provider) { create(:provider_profile, :without_default_working_hours) }
  let(:today_range) { Time.zone.today.all_day }
  let(:week_range)  { 7.days.ago.beginning_of_day..Time.current }
  let(:month_range) { 30.days.ago.beginning_of_day..Time.current }

  def completed_order!(provider:, total_cents: 1_000_00, invoice: nil)
    order = create(:commerce_order, :completed, attendant: provider)
    order.update_columns(total_cents: total_cents, invoice_id: invoice&.id)
    order
  end

  def paid_invoice!(total_cents: 1_000_00)
    create(:commerce_invoice, :inbound, :paid, total_cents: total_cents)
  end

  def occurred_event!(provider:, duration_seconds: 3600)
    starts = Time.zone.now - duration_seconds
    ends   = Time.zone.now
    create(:calendar_event,
      owner: provider,
      starts_at: starts,
      ends_at: ends,
      list_date: Date.current
    ).tap { |e| e.update_column(:status, Calendar::Event.statuses[:occured]) }
  end

  def debit_commission!(provider:, commission_amount_cents: 150_00)
    create(:commerce_commission,
      recipient: provider,
      direction: :debit,
      commission_amount_cents: commission_amount_cents
    )
  end

  def call(date_range: today_range)
    described_class.new(provider: provider, date_range: date_range).call
  end

  describe "sessions" do
    it "counts occurred events for the provider in the date range" do
      occurred_event!(provider: provider)
      other_provider = create(:provider_profile, :without_default_working_hours)
      occurred_event!(provider: other_provider)

      result = call

      expect(result[:sessions][:count]).to eq(1)
    end

    it "returns zero when no sessions occurred" do
      result = call

      expect(result[:sessions][:count]).to eq(0)
      expect(result[:sessions][:avg_duration_seconds]).to be_nil
    end

    it "calculates average duration in seconds" do
      occurred_event!(provider: provider, duration_seconds: 3600)
      occurred_event!(provider: provider, duration_seconds: 1800)

      result = call

      expect(result[:sessions][:avg_duration_seconds]).to be_within(1).of(2700)
    end
  end

  describe "orders" do
    it "counts completed orders attributed to the provider in the date range" do
      completed_order!(provider: provider, total_cents: 500_00)
      completed_order!(provider: provider, total_cents: 1_000_00)
      other_provider = create(:provider_profile, :without_default_working_hours)
      completed_order!(provider: other_provider, total_cents: 999_00)

      result = call

      expect(result[:orders][:count]).to eq(2)
    end

    it "sums and averages order totals" do
      completed_order!(provider: provider, total_cents: 500_00)
      completed_order!(provider: provider, total_cents: 1_500_00)

      result = call

      expect(result[:orders][:total]["cents"]).to eq(2_000_00)
      expect(result[:orders][:avg]["cents"]).to eq(1_000_00)
    end

    it "returns zero totals when no orders" do
      result = call

      expect(result[:orders][:count]).to eq(0)
      expect(result[:orders][:total]["cents"]).to eq(0)
    end
  end

  describe "invoices" do
    it "counts paid inbound invoices linked to provider orders" do
      invoice = paid_invoice!(total_cents: 1_000_00)
      completed_order!(provider: provider, invoice: invoice)

      other_provider = create(:provider_profile, :without_default_working_hours)
      other_invoice = paid_invoice!(total_cents: 500_00)
      completed_order!(provider: other_provider, invoice: other_invoice)

      result = call

      expect(result[:invoices][:count]).to eq(1)
      expect(result[:invoices][:total]["cents"]).to eq(1_000_00)
    end

    it "returns zero when no invoices" do
      result = call

      expect(result[:invoices][:count]).to eq(0)
      expect(result[:invoices][:total]["cents"]).to eq(0)
    end
  end

  describe "commissions" do
    it "sums debit commissions for the provider in the date range" do
      debit_commission!(provider: provider, commission_amount_cents: 150_00)
      debit_commission!(provider: provider, commission_amount_cents: 250_00)
      other_provider = create(:provider_profile, :without_default_working_hours)
      debit_commission!(provider: other_provider, commission_amount_cents: 999_00)

      result = call

      expect(result[:commissions][:count]).to eq(2)
      expect(result[:commissions][:total]["cents"]).to eq(400_00)
      expect(result[:commissions][:avg]["cents"]).to eq(200_00)
    end

    it "excludes credit commissions" do
      create(:commerce_commission, recipient: provider, direction: :credit, commission_amount_cents: 150_00)

      result = call

      expect(result[:commissions][:count]).to eq(0)
    end

    it "returns zero when no commissions" do
      result = call

      expect(result[:commissions][:count]).to eq(0)
      expect(result[:commissions][:total]["cents"]).to eq(0)
    end
  end

  describe "daily breakdown" do
    it "returns an array with date, sessions, orders, commission_cents" do
      occurred_event!(provider: provider)
      completed_order!(provider: provider, total_cents: 1_000_00)
      debit_commission!(provider: provider, commission_amount_cents: 150_00)

      result = call

      expect(result[:daily]).to be_an(Array)
      today_entry = result[:daily].find { |d| d[:date] == Date.current.iso8601 }
      expect(today_entry[:sessions]).to eq(1)
      expect(today_entry[:orders]).to eq(1)
      expect(today_entry[:commission_cents]).to eq(150_00)
    end

    it "returns an empty array when no activity" do
      result = call

      expect(result[:daily]).to eq([])
    end

    it "merges sessions and orders by date" do
      occurred_event!(provider: provider)
      # no order today

      result = call

      today_entry = result[:daily].find { |d| d[:date] == Date.current.iso8601 }
      expect(today_entry[:sessions]).to eq(1)
      expect(today_entry[:orders]).to eq(0)
    end
  end

  describe "week period" do
    it "includes data from the past 7 days" do
      occurred_event!(provider: provider)

      result = described_class.new(provider: provider, date_range: week_range).call

      expect(result[:sessions][:count]).to eq(1)
    end
  end
end
