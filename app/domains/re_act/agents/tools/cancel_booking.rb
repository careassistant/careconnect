# frozen_string_literal: true

module ReAct
  module Tools
    class CancelBooking < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts
      include BookingHelpers

      def name = "cancel_booking"
      def description = "Cancel a customer's future booking."
      def confirmable? = true

      def schema
        {booking_code: {type: :string, description: "Booking code (e.g. Qabc123)", required: true}}
      end

      def preflight(args)
        event = find_booking(args["booking_code"])
        return "no booking found for code '#{args["booking_code"]}'" unless event
        return if event.status_tentative?

        "booking '#{args["booking_code"]}' is #{event.status}, not cancellable"
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, booking_code:)
        event = find_booking(booking_code)
        return Failure[:tool_error, "no booking found for code '#{booking_code}'"] unless event
        unless event.status_tentative?
          return Failure[:tool_error, "booking '#{booking_code}' is #{event.status}, not cancellable"]
        end

        event.status_cancelled!
        broadcast_customer(event.customer) if event.customer
        broadcast_provider(event.owner) if event.owner.is_a?(Provider::Profile)
        broadcast_booking(event)

        Success(
          {
            booking_code: event.hashid,
            customer_code: event.customer_code,
            summary: "Cancelled #{event.customer_full_name}'s booking for #{event.schedule}"
          }
        )
      end
      # rubocop:enable Lint/UnusedMethodArgument
    end
  end
end
