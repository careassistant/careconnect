# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::Event, type: :model do
  let!(:account) { create(:account) }
  let!(:org) { account.organizations.first }
  let(:owner) { create(:provider_profile) }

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

    context "when the event has zero duration (starts_at == ends_at)" do
      # Simulates a corrupt DB record — bypasses the ends_at > starts_at validation.
      let(:event) do
        e = build(:calendar_event, starts_at: Time.zone.parse("2025-03-17 15:34:00"), owner: owner)
        e.ends_at = e.starts_at
        e.save!(validate: false)
        e
      end

      it "returns nil to avoid a WorkingHours invalid-range error" do
        expect(event.to_range_for("mon")).to be_nil
      end
    end

    context "when the event has sub-minute duration (start and end in the same minute)" do
      let(:event) do
        e = build(:calendar_event, starts_at: Time.zone.parse("2025-03-17 15:34:10"), owner: owner)
        e.ends_at = Time.zone.parse("2025-03-17 15:34:45")
        e.save!(validate: false)
        e
      end

      it "returns nil to avoid a WorkingHours invalid-range error" do
        expect(event.to_range_for("mon")).to be_nil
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
        expect(event.to_range_for("tue")).to \
          eq(Time.zone.parse("2025-03-18 00:00:00").to_time..Time.zone.parse("2025-03-18 23:59:59").to_time.end_of_day)
      end
    end
  end

  describe ".mark_late!" do
    let(:provider) { create(:provider_profile) }

    it "creates an all-day late-marker event owned by the provider" do
      event = described_class.mark_late!(provider: provider, date: Date.new(2026, 5, 31))

      expect(event).to be_persisted
      expect(event.owner).to eq(provider)
      expect(event.title).to eq(described_class::LATE_MARKER_TITLE)
      expect(event.starts_at.to_date).to eq(Date.new(2026, 5, 31))
      expect(event.ends_at.to_date).to eq(Date.new(2026, 5, 31))
    end

    it "is idempotent for the same provider and date" do
      described_class.mark_late!(provider: provider, date: Date.new(2026, 5, 31))

      expect do
        described_class.mark_late!(provider: provider, date: Date.new(2026, 5, 31))
      end.not_to change(described_class.late_markers, :count)
    end
  end

  describe "before_validation: ends_at recomputation on starts_at change" do
    let(:base_start) { Time.zone.parse("2026-06-21 10:00:00") }
    let(:base_end)   { Time.zone.parse("2026-06-21 11:00:00") }

    # Builds a persisted in-session event bypassing validations so tests focus
    # solely on the before_validation callback at line 120.
    let!(:in_session_event) do
      e = build(:calendar_event, owner: owner, starts_at: base_start)
      e.ends_at = base_end
      e.status  = :in_session
      e.save!(validate: false)
      e.reload
      e
    end

    context "when starts_at changes on an in_session event" do
      it "recomputes ends_at to preserve duration" do
        new_start = Time.zone.parse("2026-06-21 14:00:00")
        expected_end = new_start + in_session_event.duration

        in_session_event.starts_at = new_start
        in_session_event.valid?(context: :create_overlapping_event)

        expect(in_session_event.ends_at).to be_within(1.second).of(expected_end)
      end
    end

    context "when starts_at has not changed on an in_session event" do
      it "leaves ends_at untouched" do
        in_session_event.title = "Updated title"
        in_session_event.valid?(context: :create_overlapping_event)

        expect(in_session_event.ends_at).to eq(base_end)
      end
    end

    context "when starts_at changes but the event is not in_session" do
      let!(:upcoming_event) do
        create(:calendar_event, owner: owner, starts_at: base_start, ends_at: base_end)
      end

      it "does not recompute ends_at" do
        upcoming_event.starts_at = Time.zone.parse("2026-06-21 14:00:00")
        upcoming_event.valid?(context: :create_overlapping_event)

        expect(upcoming_event.ends_at).to eq(base_end)
      end
    end
  end

  describe "#verify_schedule_availability" do
    let!(:patient) { create(:customer_record) }
    let(:event_duration) { 1.hour.to_i }
    let(:event_title) { "Consultation" }
    let(:event_description) { "Routine check-up" }

    around(:example) do |example|
      travel_to Time.zone.now.at_beginning_of_week do
        example.run
      end
    end

    subject do
      owner.events
        .book(scheduled_date, duration: event_duration).for(patient)
        .with_details(title: event_title, description: event_description)
    end

    context "when event date is blocked" do
      let!(:booked_calendar_event) do
        create(
          :calendar_event,
          owner: owner,
          booked_date: calendar_booked_date
        )
      end

      let(:calendar_booked_date) { scheduled_date }
      let(:scheduled_date) { WorkingHours.next_working_time(1.day.from_now) }

      context "and calendar slots is 30" do
        its(:valid?) { is_expected.to be_truthy }

        context "with same list_date" do
          it "sets the queue on calendar events" do
            subject.save!
            expect(subject.position).to eq(2)
          end

          context "after noon booking" do
            let(:calendar_booked_date) { WorkingHours.next_working_time(1.day.from_now) }
            let(:scheduled_date) { WorkingHours.next_working_time(calendar_booked_date) }

            before { subject.save! }

            its(:position) { is_expected.to eq(1) }
          end
        end
      end

      context "and calendar slots is 1" do
        before { Calendar::WorkingHour.update_all(slots: 1) }

        it "invalid on queue context" do
          expect(subject.valid?(:queue)).to be_falsy
        end

        it "valid on create_overlapping_event context" do
          expect(subject.valid?(:create_overlapping_event)).to be_truthy
        end
      end
    end

    context "when scheduled event goes beyond the next day" do
      let(:scheduled_date) { Chronic.parse("11pm", now: Time.zone.now) }
      let(:event_duration) { 4.hours.to_i }

      it "creates the event at 11pm" do
        subject.save!(context: :create_overlapping_event)
        expect(subject.starts_at.hour).to eq(23)
        expect(subject.ends_at.hour).to eq(3)
        expect(subject.ends_at.day).to eq((subject.starts_at + 1.day).day)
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

      let(:scheduled_date) { 1.hour.ago + 42.seconds }

      it "creates the event" do
        expect(subject.save(context: :create_overlapping_event)).to be_truthy
      end
    end
  end
end
