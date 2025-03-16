require "rails_helper"

RSpec.describe WorkingHourSchedule, type: :model do
  # Define a test model that includes the WorkingHourSchedule concern
  with_model :TestModel do
    table do |t|
      t.string :full_name
      t.string :timezone, default: "Asia/Manila"
    end

    model do
      include WorkingHourSchedule
    end
  end

  let(:owner) { TestModel.create }
  let(:datetime) { Time.zone.now }

  around(:example) do |example|
    travel_to Time.zone.now.at_beginning_of_week do
      example.run
    end
  end

  describe "#events" do
    describe ".blocked?" do
      it "returns true if the datetime is within blocked hours" do
        # Setup test data
        owner.events.create(starts_at: datetime, ends_at: datetime + 1.hour)

        $pry = true
        expect(owner.events.blocked?(datetime)).to be_truthy
      end

      it "returns false if the datetime is not within blocked hours" do
        expect(owner.events.blocked?(datetime)).to be false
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

      context "when blocked event is 3 days" do
        let!(:booked_calendar_event_3days) do
          create(:calendar_event, owner: owner, booked_date: WorkingHours.next_working_time(1.day.ago), duration: 3.days.to_i)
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
    end

    describe ".book" do
      it "creates a new event with the specified datetime and duration" do
        event = owner.events.book(datetime, duration: 2.hours.to_i)

        expect(event.starts_at).to eq(datetime)
        expect(event.duration).to eq(2.hours.to_i)
      end

      context "when scheduled date is available to be booked" do
        let!(:guest) { create(:patient_account, :with_records) }
        let(:scheduled_date) { WorkingHours.next_working_time(2.days.from_now) }

        it "successfully booked the scheduled event" do
          expect do
            owner.events.book(scheduled_date).for(guest).save
            owner.reload
          end.to change(owner.events, :count).by(1)
        end
      end

      context "when scheduled date is not available" do
        let!(:guest) { create(:patient_account, :with_records) }
        let!(:booked_calendar_event) { create(:calendar_event, owner: owner, booked_date: scheduled_date) }
        let(:scheduled_date) { WorkingHours.next_working_time(2.days.from_now) }

        it "successfully booked the scheduled event" do
          expect(
            owner.events
                 .book(scheduled_date)
                 .for(guest)
                 .save
          ).to be_falsy
        end
      end
    end
  end

  describe "#working_hours" do
    describe ".config_working_hours" do
      let!(:monday_working_hours) { owner.working_hours.create(wday: 1, opening: 9, closing: 17) }
      let!(:tuesday_working_hours) { owner.working_hours.create(wday: 2, opening: 10, closing: 18) }

      it "returns a hash of working hours grouped by weekday" do
        expected_hours = {
          mon: {"09:00" => "17:00"},
          tue: {"10:00" => "18:00"}
        }

        expect(owner.working_hours.config_working_hours).to eq(expected_hours)
      end
    end

    describe ".available?" do
      let!(:working_hours) { owner.working_hours.setup_default_working_hours }
      let(:scheduled_date) { WorkingHours.next_working_time(Time.zone.now) }

      it "returns true if the datetime is within available working hours" do
        expect(owner.working_hours.available?(datetime.change(hour: 10))).to be true
      end

      it "returns false if the datetime is outside available working hours" do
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
          let(:scheduled_date) { WorkingHours.next_working_time(1.day.from_now) }

          it "is false for scheduled date" do
            expect(owner.working_hours.available?(scheduled_date)).to be_falsy
          end
        end

        context "with fixed upcoming holiday" do
          let!(:holiday_once_tomorrow) { create(:calendar_schedule, :once_holiday, owner: owner) }
          let(:scheduled_date) { WorkingHours.next_working_time(1.day.from_now) }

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
end
