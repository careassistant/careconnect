# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::ExpireSchedulesJob do
  let(:provider) { create(:provider_profile, name: "Expire Prov") }

  # Builds a terminating once-schedule for `provider` on `date` with a forced status/ends_at.
  def schedule_on(date, status:)
    ical = IceCube::Schedule.new(date.in_time_zone.end_of_day) do |s|
      s.add_recurrence_rule(IceCube::Rule.daily.count(1))
    end.to_ical
    s    = provider.schedules.create!(title: "Sick", rrule: ical, status: :active)
    # force the exact precondition regardless of set_status normalization:
    s.update_columns(status: Calendar::Schedule.statuses[status], ends_at: date.in_time_zone.end_of_day)
    s
  end

  it "flips a past active terminating schedule to occured" do
    past = schedule_on(3.days.ago.to_date, status: :active)
    described_class.perform_now
    expect(past.reload.status).to eq("occured")
  end

  it "flips a past upcoming terminating schedule to occured" do
    past = schedule_on(3.days.ago.to_date, status: :upcoming)
    described_class.perform_now
    expect(past.reload.status).to eq("occured")
  end

  it "leaves a future schedule untouched" do
    future = schedule_on(3.days.from_now.to_date, status: :upcoming)
    described_class.perform_now
    expect(future.reload.status).not_to eq("occured")
  end

  it "leaves recurring schedules (ends_at nil) untouched" do
    ical      = IceCube::Schedule.new(Time.zone.now) { |s| s.add_recurrence_rule(IceCube::Rule.weekly) }.to_ical
    recurring = provider.schedules.create!(title: "Weekly off", rrule: ical, status: :active)
    recurring.update_columns(status: Calendar::Schedule.statuses[:active], ends_at: nil)
    described_class.perform_now
    expect(recurring.reload.status).to eq("active")
  end

  it "continues to the next organization when one raises" do
    org = Organization.find_by(tenant_name: "acme-test-01")
    allow(Organization).to receive(:find_each).and_yield(org).and_yield(org)

    call_count = 0
    allow(org).to receive(:switch) do |&blk|
      call_count += 1
      blk.call
    end

    # Raise inside the block on the first org's switch turn; the job's rescue handles it.
    query_calls    = 0
    original_where = Calendar::Schedule.method(:where)
    allow(Calendar::Schedule).to receive(:where) do |*args, **kwargs|
      if args == [{status: %i[upcoming active]}]
        query_calls += 1
        raise "boom" if query_calls == 1
      end
      original_where.call(*args, **kwargs)
    end

    expect { described_class.perform_now }.not_to raise_error
    expect(call_count).to eq(2)
  end
end
