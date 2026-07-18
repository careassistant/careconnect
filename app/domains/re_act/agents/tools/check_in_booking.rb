# frozen_string_literal: true

module ReAct
  module Tools
    class CheckInBooking < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts
      include BookingHelpers

      def name = "check_in_booking"

      def description
        "Check in a customer who has arrived for today's booking, moving it into today's walk-in queue."
      end

      def schema
        {booking_code: {type: :string, description: "Booking code (e.g. Qabc123)", required: true}}
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      # rubocop:disable Metrics/MethodLength
      def call(context:, booking_code:)
        event = find_booking(booking_code)
        return Failure[:tool_error, "no booking found for code '#{booking_code}'"] unless event

        unless event.status_tentative?
          return Failure[:tool_error, "booking '#{booking_code}' is #{event.status}, not check-in eligible"]
        end

        unless event.starts_at.to_date == Date.current
          return Failure[
            :tool_error,
            "booking '#{booking_code}' is scheduled for #{event.starts_at.to_date}, not today"
          ]
        end

        event.update!(status: :upcoming, checkin_at: Time.zone.now)
        broadcast_customer(event.customer) if event.customer
        broadcast_provider(event.owner) if event.owner.is_a?(Provider::Profile)
        broadcast_session(event)
        broadcast_booking(event)

        Success(
          {
            booking_code: event.hashid,
            customer_code: event.customer_code,
            checkin_at: event.checkin_at.iso8601,
            summary: "Checked in #{event.customer_full_name} — now in today's queue"
          }
        )
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Metrics/MethodLength
      # rubocop:enable Lint/UnusedMethodArgument
    end
  end
end
