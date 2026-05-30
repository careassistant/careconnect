# frozen_string_literal: true

module Calendar
  module EventSummarizable
    extend ActiveSupport::Concern

    class_methods do
      def summary(date: Time.zone.today)
        SummaryReport.new(events: all).call(date:)
      end
    end

    class SummaryReport < ApplicationBase
      option :events

      def call(date: Time.zone.today)
        occurred  = summary_occurred_count(date)
        cancelled = summary_cancelled_count(date)
        trail_avg = summary_trailing_7day_avg_occurred(date)
        week_avg  = summary_same_weekday_4week_avg_occurred(date)

        {
          today_occurred: occurred,
          today_cancelled: cancelled,
          cancellation_ratio: summary_cancellation_ratio(occurred, cancelled),
          avg_duration_seconds: summary_avg_duration(date),
          trailing_7day_avg_occurred: trail_avg,
          trailing_7day_occurred_delta_pct: summary_delta_pct(occurred, trail_avg),
          same_weekday_4week_avg_occurred: week_avg,
          same_weekday_4week_occurred_delta_pct: summary_delta_pct(occurred, week_avg)
        }
      end

      private

      def summary_occurred_count(date)
        events.status_occured.where(list_date: date).count
      end

      def summary_cancelled_count(date)
        events.status_cancelled.where(list_date: date).count
      end

      def summary_trailing_7day_avg_occurred(date)
        total = (1..7).sum { |n| events.status_occured.where(list_date: date - n.days).count }
        (total / 7.0).round(2)
      end

      def summary_same_weekday_4week_avg_occurred(date)
        total = (1..4).sum { |n| events.status_occured.where(list_date: date - n.weeks).count }
        (total / 4.0).round(2)
      end

      def summary_cancellation_ratio(occurred, cancelled)
        total = occurred + cancelled
        return nil if total.zero?

        (cancelled / total.to_f * 100).round(1)
      end

      def summary_avg_duration(date)
        records = events.status_occured.where(list_date: date).pluck(:starts_at, :ends_at)
        return nil if records.empty?

        avg = records.sum { |s, e| e - s } / records.size.to_f
        avg.round(2)
      end

      def summary_delta_pct(today, avg)
        return nil if avg.zero?

        ((today - avg) / avg * 100).round(1)
      end
    end
  end
end
