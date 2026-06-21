# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Analytics::Spec do
  def call(**opts) = described_class.call(**{ model: "orders" }.merge(opts))

  it "rejects an unknown model" do
    result = call(model: "accounts")
    expect(result.query).to be_nil
    expect(result.error[:code]).to eq(:invalid_query)
    expect(result.error[:detail]).to match(/model/i)
  end

  it "rejects an unknown aggregate alias" do
    result = call(metric: "sum:secret_cents")
    expect(result.error[:detail]).to match(/metric/i)
  end

  it "rejects an unknown group_by" do
    result = call(group_by: "wormhole")
    expect(result.error[:detail]).to match(/group/i)
  end

  it "rejects a non-whitelisted filter column" do
    result = call(filters: '[{"col":"secret","op":"eq","value":"x"}]')
    expect(result.error[:detail]).to match(/filter/i)
  end

  it "rejects a date_range on a model without a date column" do
    result = call(model: "providers", date_range: "this_week")
    expect(result.error[:detail]).to match(/date/i)
  end

  it "rejects a day group on a model without a date column" do
    result = call(model: "services", group_by: "day")
    expect(result.error[:detail]).to match(/group/i)
  end

  it "builds a valid aggregate query and resolves a date preset to a Range" do
    result = call(metric: "revenue", group_by: "status", date_range: "today")
    expect(result.error).to be_nil
    q = result.query
    expect(q.mode).to eq(:aggregate)
    expect(q.metric_alias).to eq("revenue")
    expect(q.group_key).to eq("status")
    expect(q.date_range).to be_a(Range)
    expect(q.limit).to eq(described_class::GROUP_CAP)
  end

  it "caps an over-large limit and defaults records mode limit" do
    result = call(mode: "records", limit: "9999")
    expect(result.query.mode).to eq(:records)
    expect(result.query.limit).to eq(described_class::RECORD_CAP)
  end

  it "parses an explicit date_range" do
    result = call(date_range: '{"from":"2026-05-01","to":"2026-05-31"}')
    expect(result.query.date_range.begin.to_date).to eq(Date.new(2026, 5, 1))
    expect(result.query.date_range.end.to_date).to eq(Date.new(2026, 5, 31))
  end

  it "returns invalid_query on malformed filters JSON" do
    result = call(filters: "not json")
    expect(result.error[:code]).to eq(:invalid_query)
  end
end
