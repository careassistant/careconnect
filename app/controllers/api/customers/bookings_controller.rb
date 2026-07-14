# frozen_string_literal: true

module API
  module Customers
    class BookingsController < API::BaseController
      LIMIT = 10

      before_action :set_customer

      def index
        events = Calendar::Event.where(customer: @customer, status: [:upcoming, :tentative])
          .where(starts_at: Time.current..)
          .ascending_event
          .limit(LIMIT)

        render json: events.map { |e| booking_summary(e) }
      end

      private

      def set_customer
        @customer = Customer::Record.find_by_hashid(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:customer_not_found, :not_found)
      end

      def booking_summary(event)
        {
          id: event.hashid,
          title: event.title,
          starts_at: event.starts_at.iso8601,
          ends_at: event.ends_at&.iso8601,
          provider_name: event.pro_full_name,
          status: event.status
        }
      end
    end
  end
end
