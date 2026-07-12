# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Tools::Analyze::Spec do
  let(:entry) { ReAct::Tools::Analyze::Registry.fetch("orders") }

  def call(**kwargs)
    described_class.call(entry:, **kwargs)
  end

  it "returns a Validated query with defaults for blank params" do
    result = call
    expect(result.error).to be_nil
    expect(result.query.entry).to eq(entry)
    expect(result.query.metric).to eq("count")
    expect(result.query.group_key).to be_nil
    expect(result.query.filters).to eq([])
    expect(result.query.date_range).to be_nil
    expect(result.query.order).to be_nil
    expect(result.query.limit).to eq(described_class::GROUP_CAP)
  end

  it "aliases PRESETS from the records twin so presets can never drift" do
    expect(described_class::PRESETS).to equal(ReAct::Tools::Query::Spec::PRESETS)
  end

  it "resolves a known metric" do
    expect(call(metric: "revenue").query.metric).to eq("revenue")
  end

  it "rejects an unknown metric listing the available aliases" do
    result = call(metric: "profit")
    expect(result.error[:detail]).to eq('unknown metric "profit"; available: count, revenue, avg_total')
  end

  it "resolves a known group_by with its definition" do
    result = call(group_by: "status")
    expect(result.query.group_key).to eq("status")
    expect(result.query.group_def).to eq(type: :column, sql: "status")
  end

  it "rejects an unknown group_by listing the available dimensions" do
    result = call(group_by: "cashier")
    expect(result.error[:detail])
      .to eq('unknown group_by "cashier"; available: status, day, hour, provider, service, product')
  end

  it "rejects a metric without line-item semantics on a line_item group" do
    result = call(metric: "avg_total", group_by: "service")
    expect(result.error[:detail]).to eq('metric "avg_total" cannot group by "service"; use count or revenue')
  end

  it "parses enum filters and defaults op to eq" do
    result = call(filters: '[{"col":"status","value":"completed"}]')
    expect(result.error).to be_nil
    expect(result.query.filters.first).to include(op: "eq", value: "completed")
  end

  it "resolves a customer person filter to pinned polymorphic conditions, stripping a leading #" do
    customer = create(:customer_record)
    result   = call(filters: %([{"col":"customer","value":"##{customer.code}"}]))
    expect(result.error).to be_nil
    expect(result.query.filters.first[:conditions])
      .to eq(customer_type: "Customer::Record", customer_id: [customer.id])
  end

  it "returns the not_found error for an unresolvable person reference" do
    result = call(filters: '[{"col":"customer","value":"zzzzzz"}]')
    expect(result.error[:detail]).to eq("no customer found matching 'zzzzzz'")
  end

  it "returns the not_found error for a blank person reference without querying" do
    expect(ReAct::Tools::Query::Resolvers).not_to receive(:customer_ids)
    result = call(filters: '[{"col":"customer","value":"#"}]')
    expect(result.error[:detail]).to eq("no customer found matching '#'")
  end

  it "rejects any op other than eq on a person filter" do
    result = call(filters: '[{"col":"customer","op":"in","value":["a"]}]')
    expect(result.error[:detail]).to eq("operator in not allowed on customer")
  end

  it "normalizes a between filter to beginning_of_day..end_of_day" do
    result   = call(filters: '[{"col":"created_at","op":"between","value":["2026-07-01","2026-07-03"]}]')
    expect(result.error).to be_nil
    from, to = result.query.filters.first[:value]
    expect(from).to eq(Time.zone.parse("2026-07-01").beginning_of_day)
    expect(to).to eq(Time.zone.parse("2026-07-03").end_of_day)
  end

  it "rejects a malformed filters payload with the friendly shape error" do
    result = call(filters: '["status"]')
    expect(result.error[:detail]).to eq("filters must be a JSON array of {col,op,value} objects")
  end

  it "rejects an unknown filter column" do
    result = call(filters: '[{"col":"cashier_id","value":1}]')
    expect(result.error[:detail]).to eq('unknown filter column "cashier_id"')
  end

  it "resolves every preset to a Range" do
    described_class::PRESETS.each_key do |preset|
      result = call(date_range: preset)
      expect(result.error).to be_nil
      expect(result.query.date_range).to be_a(Range)
    end
  end

  it "rejects a garbage date_range" do
    result = call(date_range: "fortnight")
    expect(result.error[:detail]).to include("not a known preset")
  end

  it "resolves order aliases" do
    expect(call(order: "value desc").query.order).to eq(:value_desc)
    expect(call(order: "value_asc").query.order).to eq(:value_asc)
    expect(call(order: "weird").query.order).to eq(:key)
    expect(call.query.order).to be_nil
  end

  it "caps limit at GROUP_CAP" do
    expect(call(limit: 1000).query.limit).to eq(described_class::GROUP_CAP)
    expect(call(limit: 5).query.limit).to eq(5)
  end
end
