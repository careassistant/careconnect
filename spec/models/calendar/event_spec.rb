# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::Event, type: :model do
  let(:owner) { create(:practitioner_account, :with_organizations) }

  describe "#to_range_for" do
    let(:event) { create(:calendar_event, starts_at: starts_at, ends_at: ends_at, owner: owner) }

    context "when the event covers a single day" do
      let(:starts_at) { Time.zone.parse("2025-03-17 10:00:00") }
      let(:ends_at) { Time.zone.parse("2025-03-17 12:00:00") }

      it "returns the full range for the same weekday" do
        expect(event.to_range_for("mon")).to eq(starts_at.to_time..ends_at.to_time)
      end

      it "returns an empty range for a different weekday" do
        expect(event.to_range_for("tue")).to be_nil
      end
    end

    context "when the event spans multiple days" do
      let(:starts_at) { Time.zone.parse("2025-03-17 10:00:00") }
      let(:ends_at) { Time.zone.parse("2025-03-19 12:00:00") }

      it "returns the correct range for the start day" do
        expect(event.to_range_for("mon")).to eq(starts_at.to_time..starts_at.end_of_day.to_time)
      end

      it "returns the correct range for the end day" do
        expect(event.to_range_for("wed")).to eq(ends_at.beginning_of_day.to_time..ends_at.to_time)
      end

      it "returns the full day range for a middle day" do
        expect(event.to_range_for("tue")).to eq(Time.zone.parse("2025-03-18 00:00:00").to_time..Time.zone.parse("2025-03-18 23:59:59").to_time.end_of_day)
      end
    end
  end

  describe "#verify_schedule_availability" do
    context "when event date is blocked" do
      let!(:booked_calendar_event) do
        create(
          :calendar_event,
          owner: practitioner,
          booked_date: scheduled_date
        )
      end
      let(:scheduled_date) { WorkingHours.next_working_time(1.day.from_now) }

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
end
