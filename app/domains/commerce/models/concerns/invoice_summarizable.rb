# frozen_string_literal: true

module Commerce
  module InvoiceSummarizable
    extend ActiveSupport::Concern

    class_methods do
      def summary(date: Time.zone.today)
        SummaryReport.new(invoices: all).call(date:)
      end
    end

    class SummaryReport < ApplicationBase
      option :invoices

      def call(date: Time.zone.today)
        today_c   = summary_today_cents(date)
        trail_avg = summary_trailing_7day_avg_cents(date)
        week_avg  = summary_same_weekday_4week_avg_cents(date)

        {
          today_revenue: summary_money(today_c),
          trailing_7day_avg: summary_money(trail_avg),
          trailing_7day_delta_pct: summary_delta_pct(today_c, trail_avg),
          same_weekday_4week_avg: summary_money(week_avg),
          same_weekday_4week_delta_pct: summary_delta_pct(today_c, week_avg)
        }
      end

      private

      def summary_today_cents(date)
        invoices.inbound.paid.where(created_at: date.all_day).sum(:total_cents)
      end

      def summary_trailing_7day_avg_cents(date)
        total = invoices.inbound.paid
          .where(created_at: (date - 7.days).beginning_of_day..(date - 1.day).end_of_day)
          .sum(:total_cents)
        total / 7.0
      end

      def summary_same_weekday_4week_avg_cents(date)
        total = (1..4).sum { |n| invoices.inbound.paid.where(created_at: (date - n.weeks).all_day).sum(:total_cents) }
        total / 4.0
      end

      def summary_money(cents)
        Money.new(cents.round).to_hash.transform_keys(&:to_s)
      end

      def summary_delta_pct(today, avg)
        return nil if avg.zero?

        ((today - avg) / avg * 100).round(1)
      end
    end
  end
end
