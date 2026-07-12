# frozen_string_literal: true

require "rails_helper"

RSpec.describe WorkingHourSchedule, type: :model do
  # Define a test model that includes the WorkingHourSchedule concern
  with_model :TestModel do
    table do |t|
      t.string :full_name
      t.string :timezone, default: "Asia/Manila"
      t.jsonb :features, default: nil
    end

    model do
      include WorkingHourSchedule
      include Translation
    end
  end

  let(:owner) { TestModel.create }
  let(:datetime) { WorkingHours.next_working_time(Time.zone.now) }

  around(:example) do |example|
    travel_to Time.zone.now.at_beginning_of_week do
      example.run
    end
  end

  describe "#events" do
    describe ".blocked?" do
      it "returns true if the datetime is within blocked hours" do
        # Setup test data
        owner.events.create!(starts_at: datetime, ends_at: datetime + 1.hour)

        expect(owner.events.blocked?(datetime)).to be_truthy
      end

      it "returns false if the datetime is not within blocked hours" do
        expect(owner.events.blocked?(datetime)).to be false
      end

      it "excludes the given id from its own busy-day check (exclude:)" do
        event = owner.events.create!(starts_at: datetime, ends_at: datetime + 1.hour)

        expect(owner.events.blocked?(datetime)).to be_truthy
        expect(owner.events.blocked?(datetime, exclude: event.id)).to be false
      end

      context "when scheduled date is blocked by calendar event" do
        let!(:booked_calendar_event) { create(:calendar_event, owner: owner, booked_date: scheduled_date) }
        let(:scheduled_date) { WorkingHours.next_working_time(1.day.from_now) }

        it "is blocked for the scheduled date" do
          expect(owner.events.blocked?(scheduled_date)).to be_truthy
        end
      end

      context "when scheduled date is available by calendar event" do
        let!(:booked_calendar_event) do
          create(:calendar_event, owner: owner, booked_date: WorkingHours.next_working_time(1.day.from_now))
        end

        let(:scheduled_date) { WorkingHours.next_working_time(2.days.from_now) }

        it "is available for the scheduled date" do
          expect(owner.events.blocked?(scheduled_date)).to be_falsy
        end
      end

      context "when a booked event shares the same weekday but a DIFFERENT calendar date" do
        # Discriminates a real bug found during booking-agent design verification:
        # query_calendar_events used to filter via `.on(datetime)`, which only
        # bounds "before/after this instant" — not "on this specific day" — so
        # capacity pooled across every future date sharing a weekday+hour.
        # Every other case in this file uses dates 1-3 days apart, which
        # usually land on different weekdays and never exercised this path.
        let!(:booked_calendar_event) do
          create(:calendar_event, owner: owner, booked_date: WorkingHours.next_working_time(1.day.from_now))
        end
        let(:same_weekday_next_week) { WorkingHours.next_working_time(1.day.from_now) + 1.week }

        it "is NOT blocked for the same weekday+time one week later" do
          expect(owner.events.blocked?(same_weekday_next_week)).to be false
        end
      end

      context "when blocked event is 3 days" do
        let!(:booked_calendar_event_3days) do
          create(
            :calendar_event,
            owner: owner,
            booked_date: WorkingHours.next_working_time(1.day.ago),
            duration: 3.days.to_i
          )
        end

        let!(:booked_calendar_event_1day) do
          event = build(:calendar_event, owner: owner, booked_date: WorkingHours.next_working_time(1.day.from_now))
          event.save(context: :create_overlapping_event)
        end

        let!(:booked_calendar_event_on_3rd_day) do
          create(:calendar_event, owner: owner, booked_date: WorkingHours.next_working_time(3.days.from_now) + 1.hour)
        end

        let(:scheduled_date) { WorkingHours.next_working_time(1.day.from_now) }

        it "is blocked for the scheduled date" do
          expect(owner.events.blocked?(scheduled_date)).to be_truthy
        end
      end

      context "when an existing event has zero or sub-minute duration" do
        # Regression: a corrupt event where starts_at == ends_at (or both fall within the
        # same minute) used to cause WorkingHours::InvalidConfiguration:
        # "Invalid range: 15:34 => 15:34 - ends before it starts"
        let(:zero_duration_event) do
          build(:calendar_event, owner: owner).tap do |e|
            e.starts_at = datetime.change(sec: 0)
            e.ends_at   = e.starts_at  # bypasses ends_at > starts_at to simulate corrupt record
            e.save!(validate: false)
          end
        end

        before { zero_duration_event }

        it "does not raise WorkingHours::InvalidConfiguration" do
          expect { owner.events.blocked?(datetime) }.not_to raise_error
        end

        it "treats the slot as free (zero-duration event carries no coverage)" do
          expect(owner.events.blocked?(datetime)).to be false
        end
      end

      context "when the only booked event is cancelled" do
        it "is not blocked" do
          event = owner.events.create!(starts_at: datetime, ends_at: datetime + 1.hour)
          event.status_cancelled!

          expect(owner.events.blocked?(datetime)).to be false
        end
      end

      context "when the only booked event has occured" do
        it "is not blocked" do
          event = owner.events.create!(starts_at: datetime, ends_at: datetime + 1.hour)
          event.status_occured!

          expect(owner.events.blocked?(datetime)).to be false
        end
      end

      context "when datetime is max date limit" do
        it "returns true if the datetime is within blocked hours" do
          allow(owner.feature_flags).to receive(:max_future_date).and_return(datetime)
          expect(owner.events.blocked?(datetime)).to be_truthy
        end
      end

      context "when two booked events overlaps" do
        let!(:booked_calendar_event_one) do
          build(
            :calendar_event,
            owner: owner,
            booked_date: WorkingHours.next_working_time(1.day.from_now)
          ).tap do |event|
            event.starts_at = 1.hour.ago
            event.duration  = 1.hour
            event.save(context: :create_overlapping_event)
          end
        end

        let!(:booked_calendar_event_two) do
          build(
            :calendar_event,
            owner: owner,
            booked_date: WorkingHours.next_working_time(1.day.from_now)
          ).tap do |event|
            event.starts_at = 1.hour.ago + 42.minutes
            event.duration  = 1.hour
            event.save(context: :create_overlapping_event)
          end
        end

        let(:datetime) { 1.hour.ago }

        it "test blocked? datetime successfully" do
          expect(owner.events.status_in_session.blocked?(datetime)).to be_falsy
          expect(owner.events.blocked?(datetime)).to be_truthy
        end
      end
    end

    describe ".booked" do
      context "when the covering event has a sub-minute offset and the probe is on the hour" do
        it "selects the cluster whose truncated minute covers the datetime, not the day's first cluster" do
          owner.events.create!(starts_at: datetime.change(hour: 9), ends_at: datetime.change(hour: 10))
          afternoon = owner.events.create!(
            starts_at: datetime.change(hour: 14) + 40.seconds,
            ends_at: datetime.change(hour: 15) + 40.seconds
          )

          result = owner.events.booked(datetime.change(hour: 14))

          expect(result).to be_success
          _label, _datetime, count, events = result.value!
          expect(events).to contain_exactly(afternoon)
          expect(count).to eq(1)
        end
      end

      context "when the day has two disjoint busy clusters" do
        it "returns the events of the cluster covering the datetime, not the first cluster" do
          owner.events.create!(starts_at: datetime.change(hour: 9), ends_at: datetime.change(hour: 10))
          afternoon = owner.events.create!(starts_at: datetime.change(hour: 14), ends_at: datetime.change(hour: 15))

          result = owner.events.booked(datetime.change(hour: 14, min: 30))

          expect(result).to be_success
          _label, _datetime, count, events = result.value!
          expect(events).to contain_exactly(afternoon)
          expect(count).to eq(1)
        end
      end
    end

    describe ".book" do
      it "creates a new event with the specified datetime and duration" do
        event = owner.events.book(datetime, duration: 2.hours.to_i)

        expect(event.starts_at).to eq(datetime)
        expect(event.duration).to eq(2.hours.to_i)
      end

      context "when scheduled date is available to be booked" do
        let!(:guest) { create(:customer_record) }
        let(:scheduled_date) { WorkingHours.next_working_time(2.days.from_now) }

        it "successfully booked the scheduled event" do
          expect do
            owner.events.book(scheduled_date).for(guest).save
            owner.reload
          end.to change(owner.events, :count).by(1)
        end
      end

      context "when scheduled date is not available" do
        let!(:guest) { create(:customer_record) }
        let!(:booked_calendar_event) { create(:calendar_event, owner: owner, booked_date: scheduled_date) }
        let(:scheduled_date) { WorkingHours.next_working_time(2.days.from_now) }

        it "successfully booked the scheduled event" do
          expect(
            owner.events
                 .book(scheduled_date)
                 .for(guest)
                 .save
          ).to be_truthy
        end
      end
    end
  end

  describe "#working_hours" do
    describe ".available?" do
      let!(:working_hours) { owner.working_hours.setup_default_working_hours }
      let(:scheduled_date) { WorkingHours.next_working_time(Time.zone.now) }

      it "returns true if the datetime is within available working hours" do
        expect(owner.working_hours.available?(datetime.change(hour: 10))).to be true
      end

      it "returns false if the datetime is outside available working hours" do
        # NOTE: Test env working_hours config uses "00:00" => "23:59" (all day), so
        # setup_default_working_hours creates 24h coverage and hour 20 would pass.
        # Restrict the owner's working hours to 08:00–17:00 to make the test env-independent.
        owner.working_hours.update_all(opening: 8, closing: 17)
        expect(owner.working_hours.available?(datetime.change(hour: 20))).to be false
      end

      context "when scheduled date is within working hours" do
        it "is true for scheduled date" do
          expect(owner.working_hours.available?(scheduled_date)).to be_truthy
        end
      end

      context "when scheduled date falls into holiday" do
        context "with recurring holiday" do
          let!(:holiday_tomorrow) { create(:calendar_schedule, :recurring_holiday_tomorrow, owner: owner) }
          let(:scheduled_date) { 1.day.from_now }

          it "is false for scheduled date" do
            expect(owner.working_hours.available?(scheduled_date)).to be_falsy
          end
        end

        context "with fixed upcoming holiday" do
          let!(:holiday_once_tomorrow) { create(:calendar_schedule, :holiday_tomorrow, owner: owner) }
          let(:scheduled_date) { 1.day.from_now }

          it "is false for scheduled date" do
            expect(holiday_once_tomorrow).to be_occurrence_once
            expect(holiday_once_tomorrow).to be_status_upcoming
            expect(holiday_once_tomorrow.starts_at).to be_present
            expect(holiday_once_tomorrow.ends_at).to be_present
            expect(owner.working_hours.available?(scheduled_date)).to be_falsy
          end
        end

        context "with fixed occurred holiday" do
          let!(:holiday_once_tomorrow) { create(:calendar_schedule, :once_holiday, owner: owner, starts_at: 1.day.ago) }
          let(:scheduled_date) { WorkingHours.next_working_time(1.day.from_now) }

          it "is available for scheduled date" do
            expect(owner.working_hours.available?(scheduled_date)).to be_truthy
          end
        end
      end
    end

    describe ".setup_default_working_hours" do
      it "sets up default working hours for the owner" do
        expect { owner.working_hours.setup_default_working_hours }.to change { owner.working_hours.count }.from(0)
      end
    end
  end

  describe ".available_on" do
    let!(:available_providers) { create_list(:provider_profile, 2) }
    let!(:busy_provider) { create(:provider_profile) }
    let(:datetime) { 1.day.ago..1.day.from_now }

    context "when all providers are available" do
      subject { Provider::Profile.available_on(datetime: datetime) }

      it "also include busy provider is available" do
        is_expected.to include(busy_provider)
        is_expected.to include(*available_providers)
      end
    end

    context "when busy provider is not available tomorrow" do
      subject { Provider::Profile.available_on(datetime: datetime) }

      let(:datetime) { 1.day.from_now }

      let!(:holiday_once_tomorrow) { create(:calendar_schedule, :once_holiday, owner: busy_provider) }

      it "excludes the busy provider" do
        is_expected.to include(*available_providers)
        is_expected.not_to include(busy_provider)
      end
    end

    context "when busy provider is not available for a week" do
      subject { Provider::Profile.available_on(datetime: datetime) }

      let(:datetime) { 1.day.from_now }

      let!(:one_week_holiday) { create(:calendar_schedule, :once_holiday, owner: busy_provider) }

      it "excludes the busy provider" do
        is_expected.to include(*available_providers)
        is_expected.not_to include(busy_provider)
      end
    end

    context "when busy provider has no working hour schedule on that day" do
      subject { Provider::Profile.available_on(datetime: datetime) }

      let(:datetime) { 1.day.from_now }

      let!(:no_working_hour) { busy_provider.working_hours.where(wday: datetime.wday).delete_all }

      it "excludes the busy provider" do
        is_expected.to include(*available_providers)
        is_expected.not_to include(busy_provider)
      end
    end
  end

  describe "Profile.available_on with absence schedules" do
    # Builds an end-of-day, single-occurrence schedule for `provider` on `date`.
    # NOTE: status: is honored only when set_status doesn't fire (today's date);
    # for other dates set_status normalizes it. Use update_column post-save for a forced status.
    def absence!(provider, date, status: :active)
      ical     = IceCube::Schedule.new(date.in_time_zone.end_of_day) do |s|
        s.add_recurrence_rule(IceCube::Rule.daily.count(1))
      end.to_ical
      schedule = provider.schedules.build(title: "Sick", rrule: ical, status: status)
      schedule.save!
      schedule
    end

    let(:today) { Time.zone.now }

    it "includes a provider with no schedule" do
      p = create(:provider_profile, name: "Avail One")
      expect(Provider::Profile.where(id: p.id).available_on(datetime: today.all_day)).to include(p)
    end

    it "excludes a provider who is absent today (active)" do
      p = create(:provider_profile, name: "Avail Two")
      absence!(p, Date.current)
      expect(Provider::Profile.where(id: p.id).available_on(datetime: today.all_day)).not_to include(p)
    end

    it "does NOT exclude a provider whose only absence is past and occured" do
      p = create(:provider_profile, name: "Avail Three")
      s = absence!(p, 7.days.ago.to_date)
      s.update_column(:status, Calendar::Schedule.statuses[:occured])
      expect(Provider::Profile.where(id: p.id).available_on(datetime: today.all_day)).to include(p)
    end
  end
end
