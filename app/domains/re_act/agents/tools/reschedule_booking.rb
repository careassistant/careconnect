# frozen_string_literal: true

module ReAct
  module Tools
    class RescheduleBooking < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts
      include BookingHelpers

      def name = "reschedule_booking"
      def description = "Move an existing booking to a new date/time. Re-checks availability at the new time."
      def confirmable? = true

      def schema
        {
          booking_code: {type: :string, description: "Booking code (e.g. Qabc123)", required: true},
          starts_at: {
            type: :string,
            description: "New local date-time for the appointment, no UTC offset (e.g. 2026-07-15T10:00:00)",
            required: true
          },
          duration_minutes: {
            type: :integer,
            description: "New appointment length in minutes. Omit to keep the current duration."
          }
        }
      end

      def preflight(args)
        event = find_booking(args["booking_code"])
        return "no booking found for code '#{args["booking_code"]}'" unless event
        return "booking '#{args["booking_code"]}' is #{event.status}, not reschedulable" unless event.status_tentative?
        return if parse_datetime(args["starts_at"].to_s)

        "'#{args["starts_at"]}' is not a valid ISO8601 date-time"
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, booking_code:, starts_at:, duration_minutes: nil)
        event = find_booking(booking_code)
        return Failure[:tool_error, "no booking found for code '#{booking_code}'"] unless event
        unless event.status_tentative?
          return Failure[:tool_error, "booking '#{booking_code}' is #{event.status}, not reschedulable"]
        end

        parsed_starts_at = parse_datetime(starts_at)
        return Failure[:tool_error, "'#{starts_at}' is not a valid ISO8601 date-time"] unless parsed_starts_at

        apply_reschedule(event, parsed_starts_at, duration_minutes)
        broadcast_customer(event.customer) if event.customer
        broadcast_provider(event.owner) if event.owner.is_a?(Provider::Profile)
        broadcast_booking(event)

        Success(
          {
            booking_code: event.hashid,
            starts_at: event.starts_at.iso8601,
            ends_at: event.ends_at.iso8601,
            summary: "Rescheduled #{event.customer_full_name}'s booking to #{event.schedule}"
          }
        )
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def apply_reschedule(event, parsed_starts_at, duration_minutes)
        new_duration_minutes = duration_minutes || (event.duration / 60)
        event.starts_at      = parsed_starts_at
        event.ends_at        = parsed_starts_at + new_duration_minutes.minutes
        event.save!(context: :book)
      end
    end
  end
end
