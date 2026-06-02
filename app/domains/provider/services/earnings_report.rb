# frozen_string_literal: true

module Provider
  class EarningsReport < ApplicationBase
    option :provider
    option :date_range

    def call
      {
        sessions: sessions_data,
        orders: orders_data,
        invoices: invoices_data,
        commissions: commissions_data,
        daily: daily_data
      }
    end

    private

    def sessions_data
      scope   = provider.events.status_occured.where(list_date: date_range_as_dates)
      records = scope.pluck(:starts_at, :ends_at)

      avg = if records.any?
              (records.sum { |s, e| e - s } / records.size.to_f).round(2)
            end

      {count: records.size, avg_duration_seconds: avg}
    end

    def orders_data
      scope       = completed_provider_orders
      count       = scope.count
      total_cents = scope.sum(:total_cents)
      avg_cents   = count.zero? ? 0 : total_cents / count

      {
        count: count,
        total: money(total_cents),
        avg: money(avg_cents)
      }
    end

    def invoices_data
      scope       = Commerce::Invoice.paid.inbound.where(id: provider_invoice_ids)
      count       = scope.count
      total_cents = scope.sum(:total_cents)
      avg_cents   = count.zero? ? 0 : total_cents / count

      {
        count: count,
        total: money(total_cents),
        avg: money(avg_cents)
      }
    end

    def commissions_data
      scope       = Commerce::Commission.debit.where(recipient: provider, created_at: date_range)
      count       = scope.count
      total_cents = scope.sum(:commission_amount_cents)
      avg_cents   = count.zero? ? 0 : total_cents / count

      {
        count: count,
        total: money(total_cents),
        avg: money(avg_cents)
      }
    end

    def daily_data
      sessions_by_date = provider.events.status_occured
        .where(list_date: date_range_as_dates)
        .group(:list_date)
        .count

      orders_by_date = completed_provider_orders
        .group("DATE(created_at)")
        .count

      commissions_by_date = Commerce::Commission.debit
        .where(recipient: provider, created_at: date_range)
        .group("DATE(created_at)")
        .sum(:commission_amount_cents)

      all_dates = (sessions_by_date.keys.map(&:to_date) +
                   orders_by_date.keys.map(&:to_date) +
                   commissions_by_date.keys.map(&:to_date)).uniq.sort

      all_dates.map do |date|
        {
          date: date.iso8601,
          sessions: sessions_by_date[date] || 0,
          orders: orders_by_date[date] || 0,
          commission_cents: commissions_by_date[date] || 0
        }
      end
    end

    def completed_provider_orders
      Commerce::Order.completed.where(attendant: provider, created_at: date_range)
    end

    def provider_invoice_ids
      completed_provider_orders.where.not(invoice_id: nil).select(:invoice_id)
    end

    def date_range_as_dates
      date_range.begin.to_date..date_range.end.to_date
    end

    def money(cents)
      Money.new(cents.round).to_hash.transform_keys(&:to_s)
    end
  end
end
