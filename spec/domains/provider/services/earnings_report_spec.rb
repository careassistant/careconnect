# frozen_string_literal: true

require "rails_helper"

# NOTE: The application timezone is Asia/Manila (+08:00) but PostgreSQL stores
# timestamps in UTC and DATE() extracts the UTC date. Tests that rely on
# DATE(created_at) grouping (daily_data orders/commissions) must freeze time
# at noon UTC so that the local date and the UTC date agree. Sessions use the
# explicit `list_date` column (set to Date.current at creation), so they are
# not affected by this offset.
RSpec.describe Provider::EarningsReport do
  # Freeze at noon UTC so DATE(created_at) == Time.zone.today for any +08:00 wall clock
  around do |example|
    travel_to(Time.utc(2026, 1, 15, 12, 0, 0)) { example.run }
  end

  let(:provider) { create(:provider_profile, :without_default_working_hours) }
  let(:jan) { Time.utc(2026, 1, 1)..Time.utc(2026, 1, 31, 23, 59, 59) }
  let(:today) { Time.zone.today } # 2026-01-15 in Asia/Manila when frozen above

  # ---------------------------------------------------------------------------
  # Factory helpers
  # ---------------------------------------------------------------------------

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
    create(
      :calendar_event,
      owner: provider,
      starts_at: starts,
      ends_at: ends,
      list_date: today
    ).tap { |e| e.update_column(:status, Calendar::Event.statuses[:occured]) }
  end

  def debit_commission!(provider:, commission_amount_cents: 150_00)
    create(
      :commerce_commission,
      recipient: provider,
      direction: :debit,
      commission_amount_cents: commission_amount_cents
    )
  end

  def call(date_range: jan)
    described_class.new(provider: provider, date_range: date_range).call
  end

  # ---------------------------------------------------------------------------
  # #call — return shape
  # ---------------------------------------------------------------------------

  describe "#call" do
    it "returns a hash with exactly the expected top-level keys" do
      result = call

      expect(result.keys).to contain_exactly(:sessions, :orders, :invoices, :commissions, :daily)
    end
  end

  # ---------------------------------------------------------------------------
  # sessions_data
  # ---------------------------------------------------------------------------

  describe "sessions" do
    it "counts occurred events for the provider within the date range" do
      occurred_event!(provider: provider)
      other_provider = create(:provider_profile, :without_default_working_hours)
      occurred_event!(provider: other_provider)

      expect(call[:sessions][:count]).to eq(1)
    end

    it "excludes occurred events outside the date range" do
      occurred_event!(provider: provider)
      out_of_range = Time.utc(2026, 2, 1)..Time.utc(2026, 2, 28, 23, 59, 59)

      result = described_class.new(provider: provider, date_range: out_of_range).call

      expect(result[:sessions][:count]).to eq(0)
    end

    it "returns count 0 and nil avg_duration_seconds when there are no sessions" do
      result = call

      aggregate_failures do
        expect(result[:sessions][:count]).to eq(0)
        expect(result[:sessions][:avg_duration_seconds]).to be_nil
      end
    end

    it "calculates avg_duration_seconds as the mean across all sessions" do
      occurred_event!(provider: provider, duration_seconds: 3600)
      occurred_event!(provider: provider, duration_seconds: 1800)

      # Mean of 3600 and 1800 = 2700
      expect(call[:sessions][:avg_duration_seconds]).to be_within(1).of(2700)
    end

    it "rounds avg_duration_seconds to 2 decimal places" do
      occurred_event!(provider: provider, duration_seconds: 3601)
      occurred_event!(provider: provider, duration_seconds: 1800)

      avg = call[:sessions][:avg_duration_seconds]

      expect(avg).to eq(avg.round(2))
    end
  end

  # ---------------------------------------------------------------------------
  # orders_data
  # ---------------------------------------------------------------------------

  describe "orders" do
    it "counts completed orders attributed to the provider within the date range" do
      completed_order!(provider: provider, total_cents: 500_00)
      completed_order!(provider: provider, total_cents: 1_000_00)
      other_provider = create(:provider_profile, :without_default_working_hours)
      completed_order!(provider: other_provider, total_cents: 999_00)

      expect(call[:orders][:count]).to eq(2)
    end

    it "excludes completed orders outside the date range" do
      completed_order!(provider: provider)
      out_of_range = Time.utc(2026, 2, 1)..Time.utc(2026, 2, 28, 23, 59, 59)

      result = described_class.new(provider: provider, date_range: out_of_range).call

      expect(result[:orders][:count]).to eq(0)
    end

    it "sums order totals and computes the per-order average" do
      completed_order!(provider: provider, total_cents: 500_00)
      completed_order!(provider: provider, total_cents: 1_500_00)

      result = call

      aggregate_failures do
        expect(result[:orders][:total]["cents"]).to eq(2_000_00)
        expect(result[:orders][:avg]["cents"]).to eq(1_000_00)
      end
    end

    it "returns money hashes with string keys 'cents' and 'currency_iso'" do
      completed_order!(provider: provider)

      money_hash = call[:orders][:total]

      expect(money_hash).to include("cents" => a_kind_of(Integer), "currency_iso" => a_kind_of(String))
    end

    it "returns zero money totals and zero avg when no orders" do
      result = call

      aggregate_failures do
        expect(result[:orders][:count]).to eq(0)
        expect(result[:orders][:total]["cents"]).to eq(0)
        expect(result[:orders][:avg]["cents"]).to eq(0)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # invoices_data
  # ---------------------------------------------------------------------------

  describe "invoices" do
    it "counts paid inbound invoices linked to the provider's completed orders" do
      invoice = paid_invoice!(total_cents: 1_000_00)
      completed_order!(provider: provider, invoice: invoice)

      other_provider = create(:provider_profile, :without_default_working_hours)
      other_invoice  = paid_invoice!(total_cents: 500_00)
      completed_order!(provider: other_provider, invoice: other_invoice)

      result = call

      aggregate_failures do
        expect(result[:invoices][:count]).to eq(1)
        expect(result[:invoices][:total]["cents"]).to eq(1_000_00)
      end
    end

    it "computes the per-invoice average across multiple invoices" do
      invoice1 = paid_invoice!(total_cents: 500_00)
      invoice2 = paid_invoice!(total_cents: 1_500_00)
      completed_order!(provider: provider, invoice: invoice1)
      completed_order!(provider: provider, invoice: invoice2)

      result = call

      aggregate_failures do
        expect(result[:invoices][:count]).to eq(2)
        expect(result[:invoices][:avg]["cents"]).to eq(1_000_00)
      end
    end

    it "excludes orders without an invoice_id from the invoice lookup" do
      completed_order!(provider: provider) # no invoice

      expect(call[:invoices][:count]).to eq(0)
    end

    it "returns zero money totals and zero avg when no invoices" do
      result = call

      aggregate_failures do
        expect(result[:invoices][:count]).to eq(0)
        expect(result[:invoices][:total]["cents"]).to eq(0)
        expect(result[:invoices][:avg]["cents"]).to eq(0)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # commissions_data
  # ---------------------------------------------------------------------------

  describe "commissions" do
    it "sums debit commissions for the provider within the date range" do
      debit_commission!(provider: provider, commission_amount_cents: 150_00)
      debit_commission!(provider: provider, commission_amount_cents: 250_00)
      other_provider = create(:provider_profile, :without_default_working_hours)
      debit_commission!(provider: other_provider, commission_amount_cents: 999_00)

      result = call

      aggregate_failures do
        expect(result[:commissions][:count]).to eq(2)
        expect(result[:commissions][:total]["cents"]).to eq(400_00)
        expect(result[:commissions][:avg]["cents"]).to eq(200_00)
      end
    end

    it "excludes credit commissions" do
      create(:commerce_commission, recipient: provider, direction: :credit, commission_amount_cents: 150_00)

      expect(call[:commissions][:count]).to eq(0)
    end

    it "excludes debit commissions outside the date range" do
      debit_commission!(provider: provider)
      out_of_range = Time.utc(2026, 2, 1)..Time.utc(2026, 2, 28, 23, 59, 59)

      result = described_class.new(provider: provider, date_range: out_of_range).call

      expect(result[:commissions][:count]).to eq(0)
    end

    it "returns zero money totals and zero avg when no commissions" do
      result = call

      aggregate_failures do
        expect(result[:commissions][:count]).to eq(0)
        expect(result[:commissions][:total]["cents"]).to eq(0)
        expect(result[:commissions][:avg]["cents"]).to eq(0)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # daily_data
  # ---------------------------------------------------------------------------

  describe "daily breakdown" do
    it "returns an empty array when there is no activity in the date range" do
      expect(call[:daily]).to eq([])
    end

    it "returns entries with date (ISO 8601), sessions, orders, and commission_cents keys" do
      occurred_event!(provider: provider)

      entry = call[:daily].first

      aggregate_failures do
        expect(entry).to have_key(:date)
        expect(entry).to have_key(:sessions)
        expect(entry).to have_key(:orders)
        expect(entry).to have_key(:commission_cents)
        expect(entry[:date]).to match(/\A\d{4}-\d{2}-\d{2}\z/)
      end
    end

    it "aggregates sessions, orders, and commission_cents for the same date" do
      occurred_event!(provider: provider)
      completed_order!(provider: provider)
      debit_commission!(provider: provider, commission_amount_cents: 150_00)

      result    = call
      today_iso = today.iso8601
      entry     = result[:daily].find { |d| d[:date] == today_iso }

      aggregate_failures do
        expect(entry[:sessions]).to eq(1)
        expect(entry[:orders]).to eq(1)
        expect(entry[:commission_cents]).to eq(150_00)
      end
    end

    it "includes dates that have only session activity (orders and commissions default to 0)" do
      occurred_event!(provider: provider)

      entry = call[:daily].find { |d| d[:date] == today.iso8601 }

      aggregate_failures do
        expect(entry[:sessions]).to eq(1)
        expect(entry[:orders]).to eq(0)
        expect(entry[:commission_cents]).to eq(0)
      end
    end

    it "includes dates that have only order activity (sessions and commissions default to 0)" do
      completed_order!(provider: provider)

      entry = call[:daily].find { |d| d[:date] == today.iso8601 }

      aggregate_failures do
        expect(entry[:sessions]).to eq(0)
        expect(entry[:orders]).to eq(1)
        expect(entry[:commission_cents]).to eq(0)
      end
    end

    it "includes dates that have only commission activity (sessions and orders default to 0)" do
      debit_commission!(provider: provider, commission_amount_cents: 200_00)

      entry = call[:daily].find { |d| d[:date] == today.iso8601 }

      aggregate_failures do
        expect(entry[:sessions]).to eq(0)
        expect(entry[:orders]).to eq(0)
        expect(entry[:commission_cents]).to eq(200_00)
      end
    end

    it "returns entries sorted by date ascending" do
      # Create activity on two different dates by backdating records directly.
      # Jan 10 session: set list_date (used by sessions_by_date).
      # Jan 5 commission: set created_at (used by commissions_by_date DATE(created_at)).
      event = occurred_event!(provider: provider)
      event.update_column(:list_date, Date.new(2026, 1, 10))

      commission = debit_commission!(provider: provider)
      commission.update_column(:created_at, Time.utc(2026, 1, 5, 12, 0, 0))

      dates = call[:daily].map { |d| d[:date] }

      expect(dates).to eq(dates.sort)
    end

    it "covers the union of dates from sessions, orders, and commissions" do
      # Session on jan 10 (via list_date), commission on jan 20 (via created_at) — different days.
      event = occurred_event!(provider: provider)
      event.update_column(:list_date, Date.new(2026, 1, 10))

      commission = debit_commission!(provider: provider)
      commission.update_column(:created_at, Time.utc(2026, 1, 20, 12, 0, 0))

      dates = call[:daily].map { |d| d[:date] }

      aggregate_failures do
        expect(dates).to include("2026-01-10")
        expect(dates).to include("2026-01-20")
      end
    end
  end

  # ---------------------------------------------------------------------------
  # Date range scoping (cross-concern)
  # ---------------------------------------------------------------------------

  describe "date range scoping" do
    it "only includes data within the given date range across all sections" do
      # Create data in January (in-range)
      occurred_event!(provider: provider)
      completed_order!(provider: provider)
      debit_commission!(provider: provider)

      # Now query with a range that excludes all of January
      out_of_range = Time.utc(2026, 3, 1)..Time.utc(2026, 3, 31, 23, 59, 59)
      result       = described_class.new(provider: provider, date_range: out_of_range).call

      aggregate_failures do
        expect(result[:sessions][:count]).to eq(0)
        expect(result[:orders][:count]).to eq(0)
        expect(result[:commissions][:count]).to eq(0)
        expect(result[:daily]).to eq([])
      end
    end
  end
end
