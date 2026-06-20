# frozen_string_literal: true

module Assistant
  module Tools
    class OrdersSummaryToday < Base
      description "Today's order count, completion rate, and revenue."

      def self.read?  = true
      def self.write? = false

      def execute
        today_range     = Time.zone.now.beginning_of_day..Time.zone.now
        scope           = Commerce::Order.where(created_at: today_range)
        completed_scope = scope.where(status: Commerce::Order.statuses[:completed])
        revenue_cents   = completed_scope.sum(:total_cents)
        currency        = org_currency

        {
          count: scope.count,
          completed: completed_scope.count,
          revenue_cents: revenue_cents,
          revenue: Money.new(revenue_cents, currency).format,
          currency: currency,
          recorded_at: Time.current.iso8601
        }
      end

      private

      def org_currency
        org = Organization.current
        return "PHP" unless org

        %i[default_currency currency_code currency].each do |accessor|
          next unless org.respond_to?(accessor)

          value = org.public_send(accessor)
          return value if value.present?
        end

        "PHP"
      end
    end
  end
end
