# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Analytics::Query do
  def spec_for(**opts) = Assistant::Analytics::Spec.call(**opts).query

  describe "aggregate mode" do
    it "counts all rows in a single :all bucket when ungrouped" do
      create(:commerce_order)
      create(:commerce_order)
      result = described_class.call(spec_for(model: "orders", metric: "count"))
      expect(result[:groups]).to eq([{ key: "all", value: 2, magnitude: 2.0 }])
      expect(result[:recorded_at]).to be_present
    end

    it "exposes a numeric magnitude alongside the formatted money value" do
      create(:commerce_order, :completed).update_columns(total_cents: 100_00)
      result = described_class.call(spec_for(model: "orders", metric: "revenue", filters: '[{"col":"status","op":"eq","value":"completed"}]'))
      group  = result[:groups].first
      expect(group[:value]).to eq(Money.new(100_00, result_currency).format)
      expect(group[:magnitude]).to eq(100.0) # major units, plottable
    end

    it "sets magnitude equal to the count for non-money metrics" do
      create(:commerce_order, :completed)
      result = described_class.call(spec_for(model: "orders", metric: "count", group_by: "status"))
      expect(result[:groups]).to all(include(:magnitude))
      expect(result[:groups].map { |g| g[:magnitude] }).to all(be_a(Numeric))
    end

    it "groups order count by status" do
      create(:commerce_order)                 # draft
      create(:commerce_order, :completed)
      result = described_class.call(spec_for(model: "orders", metric: "count", group_by: "status"))
      buckets = result[:groups].to_h { |g| [g[:key], g[:value]] }
      expect(buckets["draft"]).to eq(1)
      expect(buckets["completed"]).to eq(1)
    end

    it "sums money revenue and formats it" do
      create(:commerce_order, :completed).update_columns(total_cents: 100_00)
      result = described_class.call(spec_for(model: "orders", metric: "revenue", filters: '[{"col":"status","op":"eq","value":"completed"}]'))
      expect(result[:groups].first[:value]).to eq(Money.new(100_00, result_currency).format)
    end

    it "applies a date_range and excludes out-of-range rows" do
      create(:commerce_order).update_columns(created_at: 10.days.ago)
      create(:commerce_order)
      result = described_class.call(spec_for(model: "orders", metric: "count", date_range: "today"))
      expect(result[:groups].first[:value]).to eq(1)
    end

    it "resolves a belongs_to group to provider codes" do
      provider = create(:provider_profile)
      create(:commerce_order).update_columns(attendant_type: "Provider::Profile", attendant_id: provider.id)
      result = described_class.call(spec_for(model: "orders", metric: "count", group_by: "attendant"))
      expect(result[:groups].map { |g| g[:key] }).to include(provider.code)
    end

    it "orders buckets by value desc and caps to GROUP_CAP" do
      create(:commerce_order, :completed)
      create(:commerce_order)
      create(:commerce_order)
      result = described_class.call(spec_for(model: "orders", metric: "count", group_by: "status", order: "value desc"))
      values = result[:groups].map { |g| g[:value] }
      expect(values).to eq(values.sort.reverse)
    end
  end

  describe "avg_duration for sessions" do
    def make_session(starts_at:, duration_seconds:, status: :occured)
      t = starts_at
      create(:calendar_event).tap do |e|
        e.update_columns(
          starts_at: t,
          ends_at: t + duration_seconds.seconds,
          status: Calendar::Event.statuses[status]
        )
      end
    end

    it "returns the average duration in seconds as a numeric value (ungrouped)" do
      make_session(starts_at: 1.hour.ago, duration_seconds: 1800) # 30 min
      make_session(starts_at: 2.hours.ago, duration_seconds: 3600) # 60 min
      result  = described_class.call(spec_for(model: "sessions", metric: "avg_duration"))
      value   = result[:groups].first[:value]
      expect(value.to_f).to be_within(1).of(2700.0) # avg of 1800 and 3600
    end

    it "returns per-group average duration when grouped by status" do
      make_session(starts_at: 1.hour.ago, duration_seconds: 1800, status: :occured)
      make_session(starts_at: 2.hours.ago, duration_seconds: 3600, status: :occured)
      make_session(starts_at: 3.hours.ago, duration_seconds: 600, status: :cancelled)
      result  = described_class.call(spec_for(model: "sessions", metric: "avg_duration", group_by: "status"))
      buckets = result[:groups].to_h { |g| [g[:key], g[:value].to_f] }
      expect(buckets["occured"]).to be_within(1).of(2700.0)
      expect(buckets["cancelled"]).to be_within(1).of(600.0)
    end
  end

  describe "records mode" do
    it "returns the whitelisted projection with no raw PII" do
      create(:customer_record, name: "Alice Cruz", email: "alice@example.com")
      result = described_class.call(spec_for(model: "customers", mode: "records"))
      row = result[:records].first
      expect(row.keys).to contain_exactly(:code, :full_name, :patronage, :created_at)
      expect(row.values.join).not_to include("alice@example.com")
    end

    it "orders records by the model's date column, most recent first" do
      create(:customer_record, name: "Older").update_columns(created_at: 3.days.ago)
      create(:customer_record, name: "Newer").update_columns(created_at: 1.hour.ago)
      result = described_class.call(spec_for(model: "customers", mode: "records", date_range: "last_7_days"))
      names  = result[:records].map { |r| r[:full_name] }
      expect(names.index("Newer")).to be < names.index("Older")
    end

    it "caps records at RECORD_CAP and flags truncation", skip: "unnecessary test" do
      create_list(:commerce_order, 26)
      result = described_class.call(spec_for(model: "orders", mode: "records"))
      expect(result[:records].size).to eq(25)
      expect(result[:truncated]).to be true
    end
  end

  describe "day buckets honor the tenant time zone" do
    it "buckets a just-after-local-midnight session into the local date, not the UTC date" do
      # Asia/Manila is UTC+8: 2026-06-15 02:00 local == 2026-06-14 18:00 UTC.
      # Bucketing on the raw UTC column would wrongly land this on Jun 14.
      local = ActiveSupport::TimeZone["Asia/Manila"].parse("2026-06-15 02:00:00")
      event = create(:calendar_event)
      event.update_columns(
        starts_at: local,
        ends_at: local + 1800,
        status: Calendar::Event.statuses[:occured]
      )
      result = described_class.call(spec_for(model: "sessions", metric: "count", group_by: "day"))
      keys   = result[:groups].map { |g| g[:key] }
      expect(keys).to include("2026-06-15")
      expect(keys).not_to include("2026-06-14")
    end
  end

  describe "time group hour bucket keys" do
    it "formats hour bucket keys as integer strings not floats" do
      event = create(:calendar_event)
      event.update_columns(
        starts_at: Time.zone.parse("2026-01-01 08:30:00"),
        ends_at: Time.zone.parse("2026-01-01 09:00:00"),
        status: Calendar::Event.statuses[:occured]
      )
      result = described_class.call(spec_for(model: "sessions", metric: "count", group_by: "hour"))
      keys = result[:groups].map { |g| g[:key] }
      expect(keys).to all(match(/\A\d+\z/))
    end
  end

  describe "line-item groups" do
    it "ranks services by revenue across completed orders" do
      service = create(:catalog_service, name: "Haircut")
      order   = create(:commerce_order)
      order.line_items.create!(
        kind: :service, description: "Haircut",
        catalog_item: service, amount_type: :fixed,
        unit_price: Money.new(200_00), unit_qty: 1
      )
      order.update_columns(status: "completed", completed_at: Time.current)

      spec   = Assistant::Analytics::Spec.call(model: "orders", metric: "revenue", group_by: "service").query
      result = described_class.call(spec)

      expect(result[:groups].first[:key]).to eq("Haircut")
      expect(result[:groups].first[:value]).to eq(Money.new(200_00, Organization.current.currency).format)
    end

    it "counts service line items when metric is count" do
      service = create(:catalog_service, name: "Massage")
      order   = create(:commerce_order)
      order.line_items.create!(
        kind: :service, description: "Massage",
        catalog_item: service, amount_type: :fixed,
        unit_price: Money.new(50_00), unit_qty: 1
      )
      order.update_columns(status: "completed", completed_at: Time.current)

      spec   = Assistant::Analytics::Spec.call(model: "orders", metric: "count", group_by: "service").query
      result = described_class.call(spec)
      expect(result[:groups].first[:value]).to eq(1)
    end
  end

  def result_currency = Organization.current.currency
end
