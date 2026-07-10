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
