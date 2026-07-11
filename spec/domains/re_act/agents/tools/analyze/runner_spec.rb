# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Analyze::Runner do
  def run(model, **kwargs)
    entry = ReAct::Tools::Analyze::Registry.fetch(model)
    spec  = ReAct::Tools::Analyze::Spec.call(entry:, **kwargs)
    raise spec.error[:detail] if spec.error

    described_class.call(spec.query)
  end

  it "returns an ungrouped count with recorded_at" do
    create_list(:customer_record, 2)

    result = run("customers")

    expect(result[:metric]).to eq("count")
    expect(result[:group_key]).to be_nil
    expect(result[:groups]).to eq([["all", 2]])
    expect(result[:truncated]).to be(false)
    expect(result[:recorded_at]).to be_present
  end

  it "groups by an enum column" do
    create(:commerce_order, :completed)
    create_list(:commerce_order, 2, status: :draft)

    result = run("orders", group_by: "status")

    expect(result[:groups]).to contain_exactly(["completed", 1], ["draft", 2])
  end

  it "buckets day groups in the tenant timezone, not UTC" do
    # 00:30 local (Asia/Manila, +08) is 16:30 the PREVIOUS day in UTC — a raw
    # DATE(starts_at) would land the session on the wrong local day. Created
    # at a future noon (tentative bookings must be future) then moved via
    # update_columns to dodge slot-availability validation on the odd hour.
    day   = Date.current + 7.days
    event = create(:calendar_event, :tentative_booking, booked_date: day.noon)
    event.update_columns(starts_at: Time.zone.parse("#{day} 00:30"))

    result = run("sessions", group_by: "day")

    expect(result[:groups].map(&:first)).to include(day.to_s)
    expect(result[:groups].map(&:first)).not_to include((day - 1.day).to_s)
  end

  it "pins the provider group — organization-owned queue sessions never mislabel" do
    provider = create(:provider_profile)
    create(:calendar_event, :queued_customer, to_owner: provider)
    create(:calendar_event, :queued_customer) # generic line, Organization-owned

    result = run("sessions", group_by: "provider")

    expect(result[:groups]).to eq([[provider.code, 1]])
  end

  it "excludes blocking events from session counts via the default scope" do
    create(:calendar_event, title: "Blocked", to_owner: create(:provider_profile))

    result = run("sessions")

    expect(result[:groups]).to eq([["all", 0]])
  end

  it "computes avg_duration from the SQL expression" do
    create(:calendar_event, :in_session_customer)

    result = run("sessions", metric: "avg_duration")

    expect(result[:groups].first.first).to eq("all")
    expect(result[:groups].first.last.to_f).to be > 0
  end

  it "formats money metrics with the tenant currency" do
    create(:commerce_order).update_columns(total_cents: 150_000)

    result = run("orders", metric: "revenue")

    expect(result[:groups]).to eq([["all", Money.new(150_000, "PHP").format]])
  end

  it "exposes the raw numeric magnitude for a money metric in major currency units, not raw cents" do
    create(:commerce_order, :completed).update_columns(total_cents: 150_000)

    result = run("orders", metric: "revenue")

    expect(result[:raw_values]).to eq([["all", 1_500.0]]) # 150_000 cents / 100 (PHP subunit_to_unit)
    expect(result[:groups]).to eq([["all", Money.new(150_000, "PHP").format]])
  end

  it "exposes raw_values for a non-money grouped metric, in the same order as groups" do
    create(:commerce_order, :completed)
    create_list(:commerce_order, 2, status: :draft)

    result = run("orders", group_by: "status", order: "value desc")

    expect(result[:raw_values]).to eq([["draft", 2.0], ["completed", 1.0]])
    expect(result[:groups].map(&:first)).to eq(result[:raw_values].map(&:first))
  end

  it "groups line items by catalog service, summing amount_cents for revenue" do
    order   = create(:commerce_order)
    service = create(:catalog_service)
    create(:commerce_order_item, order:, catalog_item: service)

    result = run("orders", metric: "revenue", group_by: "service")

    expect(result[:groups]).to eq([[service.name, Money.new(1000, "PHP").format]])
  end

  it "applies a resolved person filter" do
    provider = create(:provider_profile)
    create(:calendar_event, :queued_customer, to_owner: provider)
    create(:calendar_event, :queued_customer, to_owner: create(:provider_profile))

    result = run("sessions", filters: %([{"col":"provider","value":"#{provider.code}"}]))

    expect(result[:groups]).to eq([["all", 1]])
  end

  it "scopes by a date_range preset" do
    create(:calendar_event, :queued_customer, booked_date: 1.hour.from_now)
    stale = create(:calendar_event, :tentative_booking, booked_date: 2.days.from_now)

    result = run("sessions", date_range: "today")

    expect(result[:groups]).to eq([["all", 1]])
    expect(stale.reload).to be_persisted
  end

  it "orders groups by value desc (sorted on raw values before formatting)" do
    create_list(:commerce_order, 2, status: :draft)
    create(:commerce_order, :completed)

    result = run("orders", group_by: "status", order: "value desc")

    expect(result[:groups]).to eq([["draft", 2], ["completed", 1]])
  end

  it "truncates to the limit and flags truncation" do
    create(:commerce_order, status: :draft)
    create(:commerce_order, :completed)

    result = run("orders", group_by: "status", limit: 1)

    expect(result[:groups].size).to eq(1)
    expect(result[:truncated]).to be(true)
  end
end
