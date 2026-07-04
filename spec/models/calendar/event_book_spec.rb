# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::Event, ".book!" do
  let(:customer) { create(:customer_record) }
  let(:provider) { create(:provider_profile, :without_default_working_hours) }
  let(:monday) { Date.current.next_occurring(:monday) }

  before do
    create(:calendar_working_hour, owner: provider, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
  end

  it "creates an event in :tentative state at the given future date/time" do
    starts_at = monday.in_time_zone.change(hour: 10)
    event     = described_class.book!(customer: customer, provider: provider, starts_at: starts_at)

    expect(event).to be_persisted
    expect(event).to be_status_tentative
    expect(event.starts_at).to eq(starts_at)
    expect(event.ends_at).to eq(starts_at + 1.hour)
  end

  it "links customer + polymorphic owner correctly" do
    event = described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 10))
    expect(event.customer).to eq(customer)
    expect(event.owner).to eq(provider)
  end

  it "accepts an explicit ends_at instead of the default 1-hour duration" do
    starts_at = monday.in_time_zone.change(hour: 10)
    ends_at   = starts_at + 30.minutes
    event     = described_class.book!(customer: customer, provider: provider, starts_at: starts_at, ends_at: ends_at)

    expect(event.ends_at).to eq(ends_at)
  end

  it "is not capped to today (the :queue context's same-day restriction does not apply)" do
    future = 10.days.from_now.change(hour: 10)
    create(:calendar_working_hour, owner: provider, wday: future.wday, opening: 9, closing: 17, slots: 1)

    expect(described_class.book!(customer: customer, provider: provider, starts_at: future)).to be_persisted
  end

  it "rejects a booking beyond the account's max_future_date limit (default 2 weeks)" do
    beyond_limit = 3.weeks.from_now.change(hour: 10)
    create(:calendar_working_hour, owner: provider, wday: beyond_limit.wday, opening: 9, closing: 17, slots: 1)

    expect {
      described_class.book!(customer: customer, provider: provider, starts_at: beyond_limit)
    }.to raise_error(ActiveRecord::RecordInvalid, /blocked/i)
  end

  it "enforces the working hour's slot capacity on the SAME date" do
    other_customer = create(:customer_record)
    described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 10))

    expect do
      described_class.book!(customer: other_customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 10))
    end.to raise_error(ActiveRecord::RecordInvalid, /slot/i)
  end

  it "does NOT pool capacity across different dates sharing the same weekday" do
    other_customer      = create(:customer_record)
    described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 10))
    following_monday_10 = (monday + 7.days).in_time_zone.change(hour: 10)

    expect do
      described_class.book!(customer: other_customer, provider: provider, starts_at: following_monday_10)
    end.not_to raise_error
  end

  it "rejects a second same-day booking for the same customer+provider (date-aware uniqueness)" do
    described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 9))

    expect do
      described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 11))
    end.to raise_error(ActiveRecord::RecordInvalid, /currently|booked/i)
  end

  it "allows the same customer+provider to hold bookings on DIFFERENT future days" do
    described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 10))
    following_monday_11 = (monday + 7.days).in_time_zone.change(hour: 11)
    create(:calendar_working_hour, owner: provider, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 2)

    expect do
      described_class.book!(customer: customer, provider: provider, starts_at: following_monday_11)
    end.not_to raise_error
  end

  it "is transactional — failure to save rolls back the event" do
    allow_any_instance_of(described_class).to receive(:save!).and_raise(ActiveRecord::RecordInvalid.new(described_class.new))

    expect do
      described_class.book!(customer: customer, provider: provider, starts_at: monday.in_time_zone.change(hour: 10))
    rescue ActiveRecord::RecordInvalid
    end.not_to change(described_class, :count)
  end
end
