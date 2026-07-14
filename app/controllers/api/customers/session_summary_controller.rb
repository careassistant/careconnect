# frozen_string_literal: true

module API
  module Customers
    class SessionSummaryController < API::BaseController
      WEEKS_BACK = 12

      before_action :set_customer

      def show
        now         = Time.current
        start_range = (WEEKS_BACK - 1).weeks.ago(now).beginning_of_week

        counts = Hash.new(0)
        @customer.booked_events.status_occured.where(starts_at: start_range..).pluck(:starts_at).each do |starts_at|
          counts[starts_at.in_time_zone.beginning_of_week.to_date] += 1
        end

        weeks = (0...WEEKS_BACK).map do |i|
          week_start = (WEEKS_BACK - 1 - i).weeks.ago(now).beginning_of_week.to_date
          {week_start: week_start.iso8601, count: counts[week_start]}
        end

        render json: {weeks: weeks}
      end

      private

      def set_customer
        @customer = Customer::Record.find_by_hashid(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:customer_not_found, :not_found)
      end
    end
  end
end
