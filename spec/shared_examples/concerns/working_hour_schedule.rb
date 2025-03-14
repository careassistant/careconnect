# frozen_string_literal: true

RSpec.shared_examples "WorkingHourSchedule" do
  before { subject || raise(ArgumentError, "missing `subject`") }

  describe "#events" do
    describe ".blocked?" do
      context "when scheduled date is blocked by calendar event" do
        let!(:booked_calendar_event) { create(:calendar_event, owner: subject, booked_date: scheduled_date) }
        let(:scheduled_date) { WorkingHours.next_working_time(1.day.from_now) }

        it "is blocked for the scheduled date" do
          expect(subject.events.blocked?(scheduled_date)).to be_truthy
        end
      end

      context "when scheduled date is available by calendar event" do
        let!(:booked_calendar_event) do
          create(:calendar_event, owner: subject, booked_date: WorkingHours.next_working_time(1.day.from_now))
        end

        let(:scheduled_date) { WorkingHours.next_working_time(2.days.from_now) }

        around(:example) do |example|
          travel_to Time.zone.now.at_beginning_of_week do
            example.run
          end
        end

        it "is available for the scheduled date" do
          expect(subject.events.blocked?(scheduled_date)).to be_falsy
        end
      end
    end

    describe ".book" do
      context "when scheduled date is available to be booked" do
        let!(:guest) { create(:patient_account, :with_records) }
        let(:scheduled_date) { WorkingHours.next_working_time(2.days.from_now) }

        it "successfully booked the scheduled event" do
          expect do
            subject.events.book(scheduled_date).for(guest).save
            subject.reload
          end.to change(subject.events, :count).by(1)
        end
      end

      context "when scheduled date is not available" do
        let!(:guest) { create(:patient_account, :with_records) }
        let!(:booked_calendar_event) { create(:calendar_event, owner: subject, booked_date: scheduled_date) }
        let(:scheduled_date) { WorkingHours.next_working_time(2.days.from_now) }

        it "successfully booked the scheduled event" do
          expect(
            subject.events
                   .book(scheduled_date)
                   .for(guest)
                   .save
          ).to be_falsy
        end
      end
    end
  end

  describe "#working_hours" do
    describe ".available?" do
      let!(:working_hours) { subject.working_hours.setup_default_working_hours }
      let(:scheduled_date) { WorkingHours.next_working_time(Time.zone.now) }

      context "when scheduled date is within working hours" do
        it "is true for scheduled date" do
          expect(subject.working_hours.available?(scheduled_date)).to be_truthy
        end
      end

      context "when scheduled date falls into holiday" do
        context "with recurring holiday" do
          let!(:holiday_tomorrow) { create(:calendar_schedule, :recurring_holiday_tomorrow, owner: subject) }
          let(:scheduled_date) { WorkingHours.next_working_time(1.day.from_now) }

          it "is false for scheduled date" do
            expect(subject.working_hours.available?(scheduled_date)).to be_falsy
          end
        end

        context "with fixed upcoming holiday" do
          let!(:holiday_once_tomorrow) { create(:calendar_schedule, :once_holiday, owner: subject) }
          let(:scheduled_date) { WorkingHours.next_working_time(1.day.from_now) }

          it "is false for scheduled date" do
            expect(holiday_once_tomorrow).to be_occurrence_once
            expect(holiday_once_tomorrow).to be_status_upcoming
            expect(holiday_once_tomorrow.starts_at).to be_present
            expect(holiday_once_tomorrow.ends_at).to be_present
            expect(subject.working_hours.available?(scheduled_date)).to be_falsy
          end
        end

        context "with fixed occurred holiday" do
          let!(:holiday_once_tomorrow) { create(:calendar_schedule, :once_holiday, owner: subject, date: 1.day.ago) }
          let(:scheduled_date) { WorkingHours.next_working_time(1.day.from_now) }

          it "is available for scheduled date" do
            expect(subject.working_hours.available?(scheduled_date)).to be_truthy
          end
        end
      end
    end

    describe ".config_working_hours" do
      let!(:working_hours) { subject.working_hours.setup_default_working_hours }

      it "returns a hash configuration for working_hours" do
        expect(subject.working_hours.config_working_hours).to eq(WorkingHours::Config.working_hours)
      end
    end

    describe ".setup_default_working_hours" do
      it "initialize the working_hours" do
        expect do
          subject.working_hours.setup_default_working_hours
          subject.reload
        end.to change(subject.working_hours, :count)
      end
    end
  end
end
