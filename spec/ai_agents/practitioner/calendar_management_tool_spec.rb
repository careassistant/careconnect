require "rails_helper"

RSpec.describe Practitioner::CalendarManagementTool, type: :model do
  let(:practitioner) { create(:practitioner_account, :setup_default_working_hours) }
  let(:tool) { described_class.new(practitioner: practitioner) }

  describe "#create_event" do
    it "creates a new event with valid details" do
      result = tool.create_event(
        event_date: "2025-03-20",
        event_time: "14:00",
        event_duration: 60,
        event_title: "Consultation",
        event_description: "Routine check-up"
      )
      expect(result).to include("Event created for practitioner")
    end

    it "returns an error for an invalid patient code" do
      result = tool.create_event(
        event_date: "2025-03-20",
        event_time: "14:00",
        patient_code: "INVALID_CODE"
      )
      expect(result).to include("does not exists")
    end

    context "when event date is blocked" do
      let!(:booked_calendar_event) do
        create(
          :calendar_event,
          owner: practitioner,
          booked_date: scheduled_date
        )
      end

      let!(:booked_calendar_event_3days) do
        create(
          :calendar_event,
          owner: practitioner,
          booked_date: scheduled_date,
          duration: 3.days.to_i
        )
      end

      let(:scheduled_date) { WorkingHours.next_working_time(1.day.from_now) }

      before { Calendar::WorkingHour.update_all(slots: 1) }

      it "fails to create the calendar event" do
        result = tool.create_event(
          event_date: I18n.l(scheduled_date.to_date),
          event_time: I18n.l(scheduled_date, format: :time_only),
          event_title: "Consultation",
          event_description: "Routine check-up"
        )
        expect(result).to include("is blocked")
        expect(result).to include(tool.t(:suggest_force_create_event))
      end

      it "forcefully create the overlapping calendar event" do
        result = tool.create_event(
          event_date: I18n.l(scheduled_date.to_date),
          event_time: I18n.l(scheduled_date, format: :time_only),
          event_title: "Consultation",
          event_description: "Routine check-up",
          force: true
        )
        expect(result).to include("Event created for practitioner")
      end
    end

    context "when scheduled event goes beyond the next day" do
      let(:scheduled_date) { Chronic.parse("11pm") }

      it "creates the event at 11pm" do
        result = tool.create_event(
          event_date: I18n.l(scheduled_date.to_date),
          event_time: I18n.l(scheduled_date, format: :time_only),
          event_title: "Consultation",
          event_description: "Routine check-up",
          event_duration: 2.hours.to_i,
          force: true
        )
        expect(result).to include("Event created for practitioner")
      end
    end
  end

  describe "#queue_patient" do
    let(:patient) { create(:patient_record) }

    around(:example) do |example|
      travel_to Time.zone.now.at_beginning_of_week do
        example.run
      end
    end

    it "queue's a new event with valid details" do
      result = tool.queue_patient(
        patient_code: patient.code
      )
      expect(result).to include("Event created for practitioner")
      expect(practitioner.events.list.count).to eq(1)
      expect(practitioner.events.list.first.position).to eq(1)
    end
  end

  describe "#query_events" do
    it "returns no events message when there are no events" do
      result = tool.query_events(start_date_time: "2025-03-20")
      expect(result).to include("No events found")
    end

    # Additional tests for querying events can be added here
  end
end
