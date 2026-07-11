# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Query::Runner do
  let(:entry) { ReAct::Tools::Query::Registry.fetch("sessions") }

  def run(**kwargs)
    spec = ReAct::Tools::Query::Spec.call(entry:, **kwargs)
    raise spec.error[:detail] if spec.error

    described_class.call(spec.query)
  end

  it "returns empty rows when nothing matches" do
    result = run(filters: '[{"col":"status","op":"eq","value":"in_session"}]')
    expect(result[:rows]).to eq([])
    expect(result[:truncated]).to be(false)
    expect(result[:recorded_at]).to be_present
  end

  it "always applies the registry default scope — customer-less events never appear" do
    create(:calendar_event, title: "Blocked", to_owner: create(:provider_profile))

    result = run

    expect(result[:rows]).to eq([])
  end

  it "filters by enum status and projects through the registry projection" do
    create(:calendar_event, :queued_customer)
    in_session = create(:calendar_event, :in_session_customer)

    result = run(filters: '[{"col":"status","op":"eq","value":"in_session"}]')

    expect(result[:rows].size).to eq(1)
    row = result[:rows].first
    expect(row[:code]).to eq(in_session.hashid)
    expect(row[:status]).to eq("in_session")
    expect(row.keys.map(&:to_s)).to eq(entry[:columns])
  end

  it "filters by the provider person filter through resolved pinned conditions" do
    provider = create(:provider_profile)
    create(:calendar_event, :queued_customer) # generic line, other owner
    mine     = create(:calendar_event, :queued_customer, to_owner: provider)

    result = run(filters: %([{"col":"provider","value":"#{provider.code}"}]))

    expect(result[:rows].map { |r| r[:code] }).to eq([mine.hashid])
  end

  it "scopes by a date_range preset on starts_at" do
    create(:calendar_event, :queued_customer, booked_date: 2.days.ago)
    today = create(:calendar_event, :queued_customer, booked_date: 1.hour.from_now)

    result = run(date_range: "today")

    expect(result[:rows].map { |r| r[:code] }).to eq([today.hashid])
  end

  it "orders newest-first and flags truncation when over the limit" do
    earlier = create(:calendar_event, :queued_customer, booked_date: 1.hour.from_now)
    later   = create(:calendar_event, :queued_customer, booked_date: 2.hours.from_now)

    result = run(limit: 1)

    expect(result[:rows].map { |r| r[:code] }).to eq([later.hashid])
    expect(result[:truncated]).to be(true)
    expect(earlier.reload).to be_persisted
  end

  it "preloads polymorphic customer/owner associations instead of querying per row" do
    provider = create(:provider_profile)
    create_list(:calendar_event, 3, :queued_customer, to_owner: provider)

    association_queries = []

    subscriber = lambda do |*, payload|
      next unless payload[:sql].match?(/\ASELECT/i) && payload[:sql].match?(/"customer_records"|"provider_profiles"/)

      association_queries << payload[:sql]
    end

    result = nil
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
      result = run
    end

    expect(result[:rows].size).to eq(3)
    expect(result[:rows]).to all(include(customer_name: be_present, provider_code: provider.code))
    # preload issues one batched query per association (IN clause) — not one
    # per row, which an unpreloaded N+1 would produce.
    expect(association_queries.size).to eq(2)
  end

  it "includes an event on the last day for a between filter (end_of_day upper bound)" do
    # :queued_customer forbids future starts_at (validated on: :queue), so use
    # :tentative_booking for events spanning future days. A naive Postgres
    # date-string BETWEEN casts the upper bound to midnight, excluding any
    # daytime hour on the "to" day — not just the last few minutes of it.
    today       = Time.zone.today
    tomorrow    = today + 1.day
    on_last_day = create(:calendar_event, :tentative_booking, booked_date: tomorrow.noon)
    create(:calendar_event, :tentative_booking, booked_date: (tomorrow + 1.day).noon) # outside the range

    result = run(filters: %([{"col":"starts_at","op":"between","value":["#{today}","#{tomorrow}"]}]))

    expect(result[:rows].map { |r| r[:code] }).to eq([on_last_day.hashid])
  end

  it "applies the customers default scope — stale anonymous customers never appear" do
    identified = create(:customer_record)
    today_anon = create(:customer_record, email: nil, msisdn: nil)
    create(:customer_record, email: nil, msisdn: nil, created_at: 2.days.ago) # stale walk-in

    customers = ReAct::Tools::Query::Registry.fetch("customers")
    spec      = ReAct::Tools::Query::Spec.call(entry: customers)

    result = described_class.call(spec.query)

    expect(result[:rows].map { |r| r[:code] }).to contain_exactly(identified.code, today_anon.code)
  end

  it "filters customers by the customer person filter (name or code)" do
    create(:customer_record)
    target = create(:customer_record)

    customers = ReAct::Tools::Query::Registry.fetch("customers")
    spec      = ReAct::Tools::Query::Spec.call(
      entry: customers, filters: %([{"col":"customer","value":"#{target.code}"}])
    )

    result = described_class.call(spec.query)

    expect(result[:rows].map { |r| r[:code] }).to eq([target.code])
  end

  it "filters providers by the provider person filter (name or code)" do
    create(:provider_profile)
    target = create(:provider_profile)

    providers = ReAct::Tools::Query::Registry.fetch("providers")
    spec      = ReAct::Tools::Query::Spec.call(
      entry: providers, filters: %([{"col":"provider","value":"#{target.code}"}])
    )

    result = described_class.call(spec.query)

    expect(result[:rows].map { |r| r[:code] }).to eq([target.code])
  end

  it "filters providers by the availability virtual filter (busy = in session)" do
    busy = create(:provider_profile)
    free = create(:provider_profile)
    create(:calendar_event, :in_session_customer, to_owner: busy)

    providers = ReAct::Tools::Query::Registry.fetch("providers")
    rows_for  = lambda do |value|
      spec = ReAct::Tools::Query::Spec.call(
        entry: providers, filters: %([{"col":"availability","value":"#{value}"}])
      )
      described_class.call(spec.query)[:rows]
    end

    expect(rows_for.call("busy").map { |r| r[:code] }).to eq([busy.code])
    expect(rows_for.call("available").map { |r| r[:code] }).to eq([free.code])
  end

  it "treats a provider marked absent today as off_today, never available" do
    off  = create(:provider_profile)
    free = create(:provider_profile)
    Calendar::Schedule.mark_unavailable!(provider: off, reason: :sick)

    providers = ReAct::Tools::Query::Registry.fetch("providers")
    rows_for  = lambda do |value|
      spec = ReAct::Tools::Query::Spec.call(
        entry: providers, filters: %([{"col":"availability","value":"#{value}"}])
      )
      described_class.call(spec.query)[:rows]
    end

    expect(rows_for.call("off_today").map { |r| r[:code] }).to eq([off.code])
    expect(rows_for.call("available").map { |r| r[:code] }).to eq([free.code])

    all_rows = described_class.call(
      ReAct::Tools::Query::Spec.call(entry: providers).query
    )[:rows].index_by { |r| r[:code] }
    expect(all_rows[off.code][:availability]).to eq("off_today")
    expect(all_rows[free.code][:availability]).to eq("available")
  end

  it "answers provider availability/next_free_at from preloaded associations, not per-row queries" do
    create_list(:provider_profile, 3)
    providers = ReAct::Tools::Query::Registry.fetch("providers")
    spec      = ReAct::Tools::Query::Spec.call(entry: providers)

    association_queries = []
    subscriber          = lambda do |*, payload|
      next unless payload[:sql].match?(/\ASELECT/i) && payload[:sql].match?(/"calendar_events"|"calendar_schedules"/)

      association_queries << payload[:sql]
    end

    result = nil
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
      result = described_class.call(spec.query)
    end

    expect(result[:rows].size).to eq(3)
    # one batched query per preloaded association (IN clause) — not one per row
    expect(association_queries.size).to eq(2)
  end

  it "lists invoices and pins the person filters to the polymorphic recipient" do
    customer = create(:customer_record)
    invoice  = create(:commerce_invoice, recipient: customer, status: :paid)
    create(:commerce_invoice, :outbound) # provider payout — other recipient type

    invoices = ReAct::Tools::Query::Registry.fetch("invoices")
    spec     = ReAct::Tools::Query::Spec.call(
      entry: invoices, filters: %([{"col":"customer","value":"#{customer.code}"}])
    )

    result = described_class.call(spec.query)

    expect(result[:rows].map { |r| r[:code] }).to eq([invoice.hashid])
    expect(result[:rows].first).to include(
      status: "paid", direction: "inbound", recipient: customer.full_name
    )
  end

  it "lists a model without a date column deterministically" do
    create(:provider_profile)
    create(:provider_profile)
    providers = ReAct::Tools::Query::Registry.fetch("providers")
    spec      = ReAct::Tools::Query::Spec.call(entry: providers)

    result = described_class.call(spec.query)

    expect(result[:rows].size).to eq(2)
    expect(result[:rows].first.keys.map(&:to_s)).to eq(providers[:columns])
  end
end
