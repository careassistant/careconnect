# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::Event, "schedule blocking" do
  let!(:account) { create(:account) }
  let(:owner) { create(:provider_profile) }
  let(:day) { 1.day.from_now }

  around(:example) do |example|
    travel_to Time.zone.now.at_beginning_of_week do
      example.run
    end
  end

  describe "interval overlap (whole span, not just the ends_at instant)" do
    let!(:existing) { create(:calendar_event, owner: owner, booked_date: day.change(hour: 10)) }

    it "blocks an event that fully contains an existing event" do
      event = build(:calendar_event, owner: owner, booked_date: day.change(hour: 9), duration: 3.hours.to_i)

      expect(event.valid?).to be(false)
      expect(event.errors.of_kind?(:ends_at, :blocked)).to be(true)
    end

    it "allows a partially overlapping slot event while the hour still has slot capacity" do
      event = build(:calendar_event, owner: owner, booked_date: day.change(hour: 10, min: 30))

      expect(event.valid?).to be(true)
    end

    it "blocks a partially overlapping slot event when the slot capacity is used up" do
      Calendar::WorkingHour.update_all(slots: 1)
      event = build(:calendar_event, owner: owner, booked_date: day.change(hour: 10, min: 30))

      expect(event.valid?).to be(false)
      expect(event.errors.of_kind?(:ends_at, :blocked)).to be(true)
    end

    it "allows an event that ends exactly when the existing event starts (abutment)" do
      event = build(:calendar_event, owner: owner, booked_date: day.change(hour: 9))

      expect(event.valid?).to be(true)
    end

    it "allows an event that starts exactly when the existing event ends (abutment)" do
      event = build(:calendar_event, owner: owner, booked_date: day.change(hour: 11))

      expect(event.valid?).to be(true)
    end

    it "allows an identical-range event (slot stacking; capacity is enforced on :queue/:book)" do
      event = build(:calendar_event, owner: owner, booked_date: day.change(hour: 10))

      expect(event.valid?).to be(true)
    end

    it "blocks an identical-range event when the slot capacity is used up" do
      Calendar::WorkingHour.update_all(slots: 1)
      event = build(:calendar_event, owner: owner, booked_date: day.change(hour: 10))

      expect(event.valid?).to be(false)
      expect(event.errors.of_kind?(:ends_at, :blocked)).to be(true)
    end
  end

  describe "blocker statuses" do
    it "does not block against a cancelled event" do
      cancelled = create(:calendar_event, owner: owner, booked_date: day.change(hour: 10))
      cancelled.status_cancelled!
      event     = build(:calendar_event, owner: owner, booked_date: day.change(hour: 9, min: 30))

      expect(event.valid?).to be(true)
    end

    it "does not block against an occured event" do
      occured = create(:calendar_event, owner: owner, booked_date: day.change(hour: 10))
      occured.status_occured!
      event   = build(:calendar_event, owner: owner, booked_date: day.change(hour: 9, min: 30))

      expect(event.valid?).to be(true)
    end

    it "still blocks against a status-less (NULL) full-day late marker" do
      described_class.mark_late!(provider: owner, date: Date.current)
      event = build(:calendar_event, owner: owner, booked_date: Time.zone.now.change(hour: 10))

      expect(described_class.late_markers.last.status).to be_nil
      expect(event.valid?).to be(false)
      expect(event.errors.of_kind?(:ends_at, :blocked)).to be(true)
    end
  end

  describe "starting a queued session" do
    let(:first_customer) { create(:customer_record) }
    let(:second_customer) { create(:customer_record) }

    it "allows starting an earlier-queued session while a later walk-in is queued" do
      first_event = described_class.enqueue!(customer: first_customer, provider: owner)
      travel 10.minutes
      described_class.enqueue!(customer: second_customer, provider: owner)

      expect { first_event.status_in_session! }.not_to raise_error
    end

    it "allows starting a queued session when a cancelled booking overlaps its end" do
      booking     = described_class.book!(
        customer: second_customer, provider: owner, starts_at: 30.minutes.from_now
      )
      first_event = described_class.enqueue!(customer: first_customer, provider: owner)
      booking.status_cancelled!

      expect { first_event.status_in_session! }.not_to raise_error
    end

    it "allows starting a queued session while an active slot booking overlaps later" do
      described_class.book!(
        customer: second_customer, provider: owner, starts_at: 30.minutes.from_now
      )
      first_event = described_class.enqueue!(customer: first_customer, provider: owner)

      expect { first_event.status_in_session! }.not_to raise_error
    end

    it "still refuses to start a session overlapping a non-slot block event" do
      create(
        :calendar_event,
        owner: owner,
        booked_date: 30.minutes.from_now,
        duration: 3.hours.to_i
      )
      first_event = described_class.enqueue!(customer: first_customer, provider: owner)

      expect { first_event.status_in_session! }.to raise_error(ActiveRecord::RecordInvalid, /blocked/i)
    end
  end

  describe "duration refresh on direct span reassignment (reschedule)" do
    let!(:existing) { create(:calendar_event, owner: owner, booked_date: day.change(hour: 12)) }
    let(:booking) { create(:calendar_event, owner: owner, booked_date: day.change(hour: 10)) }

    it "refreshes duration from the new span when ends_at is reassigned" do
      booking.ends_at = booking.starts_at + 3.hours
      booking.valid?

      expect(booking.duration).to eq(3.hours.to_i)
    end

    it "hard-blocks a booking stretched past slot size over another event" do
      booking.ends_at = booking.starts_at + 3.hours

      expect(booking.valid?).to be(false)
      expect(booking.errors.of_kind?(:ends_at, :blocked)).to be(true)
    end
  end

  describe "conflicts outside the owner's working hours" do
    let(:provider) { create(:provider_profile, :without_default_working_hours) }
    let(:monday) { Date.current.next_occurring(:monday) }
    let!(:working_hour) do
      create(:calendar_working_hour, owner: provider, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 2)
    end

    it "does not block a new booking when the conflicting slot sits outside narrowed working hours" do
      create(:calendar_event, owner: provider, booked_date: monday.in_time_zone.change(hour: 10, min: 30))
      working_hour.update!(opening: 11)
      event = build(:calendar_event, owner: provider, booked_date: monday.in_time_zone.change(hour: 11))

      expect(event.valid?).to be(true)
    end
  end

  describe "write serialization (advisory lock)" do
    # with_advisory_lock's PostgreSQL keys: classid = crc32(name) & 0x7fffffff,
    # objid = 0 (no prefix env). The pid filter proves the lock is held by the
    # same backend running the save transaction.
    def advisory_lock_held?(lock_name)
      classid = Zlib.crc32(lock_name) & 0x7fffffff
      described_class.connection.select_value(<<~SQL.squish).present?
        SELECT 1 FROM pg_locks
        WHERE locktype = 'advisory' AND granted
          AND pid = pg_backend_pid()
          AND classid = #{classid} AND objid = 0
        LIMIT 1
      SQL
    end

    it "holds a tenant+owner advisory lock for the rest of the transaction after a save" do
      customer = create(:customer_record)
      described_class.enqueue!(customer: customer, provider: owner)

      expect(
        advisory_lock_held?("#{Apartment::Tenant.current}:calendar:Provider::Profile:#{owner.id}")
      ).to be(true)
    end

    it "locks organization-pool writes on the events connection with a tenant-qualified key" do
      customer = create(:customer_record)
      described_class.enqueue!(customer: customer, provider: Organization.current)

      expect(
        advisory_lock_held?("#{Apartment::Tenant.current}:calendar:Organization:#{Organization.current.id}")
      ).to be(true)
    end
  end

  describe "active customer-day unique index (DB backstop)" do
    it "rejects a second active same-day event for the same customer past validations" do
      customer          = create(:customer_record)
      described_class.enqueue!(customer: customer, provider: owner)
      duplicate         = build(:calendar_event, owner: owner, customer: customer, booked_date: Time.zone.now)
      duplicate.ends_at = duplicate.starts_at + 1.hour
      duplicate.status  = :upcoming

      expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe "validation query budget" do
    def count_select_queries(&)
      count   = 0
      counter = lambda do |_name, _start, _finish, _id, payload|
        count += 1 if payload[:sql].match?(/\ASELECT/i) && payload[:name] != "SCHEMA"
      end
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &)
      count
    end

    it "stays bounded regardless of how many distinct-time conflicts overlap the span" do
      create(:calendar_event, owner: owner, booked_date: day.change(hour: 10, min: 5))
      create(:calendar_event, owner: owner, booked_date: day.change(hour: 10, min: 25))
      create(:calendar_event, owner: owner, booked_date: day.change(hour: 10, min: 45))
      event = build(:calendar_event, owner: owner, booked_date: day.change(hour: 10))

      expect(count_select_queries { event.valid? }).to be <= 8
    end
  end

  describe "#slot? classification" do
    it "classifies a span fractionally longer than an hour as non-slot (no integer truncation)" do
      event         = build(:calendar_event, owner: owner, booked_date: day.change(hour: 10))
      event.ends_at = day.change(hour: 11) + 0.4.seconds
      event.save!(validate: false)

      expect(event.reload.slot?).to be(false)
    end

    it "falls back to duration for a new record without an ends_at" do
      event = described_class.new(starts_at: day.change(hour: 10))

      expect(event.slot?).to be(true)
    end
  end

  describe "nil safety" do
    it "reports validation errors instead of raising when starts_at is nil" do
      event = described_class.new

      expect(event.valid?).to be(false)
      expect(event.errors[:starts_at]).to be_present
    end

    it "loads a persisted record with a nil ends_at without raising" do
      event = create(:calendar_event, owner: owner, booked_date: day.change(hour: 10))
      event.update_column(:ends_at, nil)

      expect { described_class.find(event.id) }.not_to raise_error
    end
  end

  describe "ends_at must be after starts_at for every status" do
    it "rejects a tentative booking with an explicit ends_at before starts_at" do
      expect do
        described_class.book!(
          customer: create(:customer_record),
          provider: owner,
          starts_at: day.change(hour: 10),
          ends_at: day.change(hour: 9)
        )
      end.to raise_error(ActiveRecord::RecordInvalid, /greater than/i)
    end

    it "rejects an event whose ends_at equals starts_at" do
      event         = build(:calendar_event, owner: owner, booked_date: day.change(hour: 10))
      event.ends_at = event.starts_at

      expect(event.valid?).to be(false)
      expect(event.errors.of_kind?(:ends_at, :greater_than)).to be(true)
    end
  end

  describe "slot capacity counting" do
    let(:provider) { create(:provider_profile, :without_default_working_hours) }
    let(:monday) { Date.current.next_occurring(:monday) }

    before do
      create(:calendar_working_hour, owner: provider, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 2)
    end

    it "counts identical-range bookings individually against slot capacity" do
      2.times do
        described_class.book!(
          customer: create(:customer_record),
          provider: provider,
          starts_at: monday.in_time_zone.change(hour: 10)
        )
      end

      expect do
        described_class.book!(
          customer: create(:customer_record),
          provider: provider,
          starts_at: monday.in_time_zone.change(hour: 10)
        )
      end.to raise_error(ActiveRecord::RecordInvalid, /slot/i)
    end
  end
end
