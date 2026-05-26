# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::EventSummarizable do
  def occurred_event(date:, duration: 3600)
    create(:calendar_event, status: :occured, list_date: date, duration: duration)
  end

  def cancelled_event(date:)
    create(:calendar_event, status: :cancelled, list_date: date)
  end

  describe "Calendar::Event.summary" do
    subject(:result) { Calendar::Event.summary(date: date) }

    let(:date) { Time.zone.today }

    context "today_occurred" do
      it "counts occurred events on the given date" do
        occurred_event(date: date)
        occurred_event(date: date)
        expect(result[:today_occurred]).to eq(2)
      end

      it "excludes cancelled events from occurred count" do
        cancelled_event(date: date)
        expect(result[:today_occurred]).to eq(0)
      end
    end

    context "today_cancelled" do
      it "counts cancelled events on the given date" do
        cancelled_event(date: date)
        cancelled_event(date: date)
        expect(result[:today_cancelled]).to eq(2)
      end
    end

    context "cancellation_ratio" do
      it "computes cancelled / total * 100 rounded to 1 decimal" do
        occurred_event(date: date)
        occurred_event(date: date)
        occurred_event(date: date)
        cancelled_event(date: date)
        expect(result[:cancellation_ratio]).to eq(25.0)
      end

      it "returns nil when there are no sessions today" do
        expect(result[:cancellation_ratio]).to be_nil
      end

      it "returns 100.0 when all sessions are cancelled" do
        cancelled_event(date: date)
        expect(result[:cancellation_ratio]).to eq(100.0)
      end
    end

    context "avg_duration_seconds" do
      it "returns average duration of occurred events in seconds" do
        occurred_event(date: date, duration: 1800)
        occurred_event(date: date, duration: 3600)
        expect(result[:avg_duration_seconds]).to eq(2700)
      end

      it "returns nil when there are no occurred events today" do
        cancelled_event(date: date)
        expect(result[:avg_duration_seconds]).to be_nil
      end
    end

    context "trailing_7day_avg_occurred" do
      it "averages occurred count over 7 days before today" do
        (1..7).each { |n| occurred_event(date: date - n.days) }
        expect(result[:trailing_7day_avg_occurred]).to eq(1.0)
      end

      it "excludes today from the trailing average" do
        occurred_event(date: date)
        occurred_event(date: date)
        (1..7).each { |n| occurred_event(date: date - n.days) }
        expect(result[:trailing_7day_avg_occurred]).to eq(1.0)
      end
    end

    context "same_weekday_4week_avg_occurred" do
      it "averages occurred count over same weekday for 4 prior weeks" do
        (1..4).each { |n| occurred_event(date: date - n.weeks) }
        expect(result[:same_weekday_4week_avg_occurred]).to eq(1.0)
      end
    end

    context "delta percentages" do
      it "computes trailing_7day_occurred_delta_pct correctly" do
        (1..7).each { |n| occurred_event(date: date - n.days) }
        occurred_event(date: date)
        occurred_event(date: date)
        # avg = 1.0, today = 2 → +100.0%
        expect(result[:trailing_7day_occurred_delta_pct]).to eq(100.0)
      end

      it "returns nil for trailing delta when no historical data" do
        expect(result[:trailing_7day_occurred_delta_pct]).to be_nil
      end

      it "computes same_weekday_4week_occurred_delta_pct correctly" do
        (1..4).each { |n| occurred_event(date: date - n.weeks) }
        occurred_event(date: date)
        occurred_event(date: date)
        expect(result[:same_weekday_4week_occurred_delta_pct]).to eq(100.0)
      end

      it "returns nil for weekday delta when no historical data" do
        expect(result[:same_weekday_4week_occurred_delta_pct]).to be_nil
      end
    end
  end
end
