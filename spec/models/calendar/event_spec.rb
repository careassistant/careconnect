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
end
