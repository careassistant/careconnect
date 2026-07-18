# frozen_string_literal: true

module ReAct
  module Tools
    class BookAppointment < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts
      include BookingHelpers

      def name = "book_appointment"

      def description
        "Schedule a future appointment for a customer with a provider (not today's walk-in " \
          "queue). Reports back a conflict reason if the time is unavailable so a different " \
          "time can be proposed."
      end

      def schema
        {
          customer_code: {type: :string, description: "Customer code (e.g. CABC1)", required: true},
          provider_code: {type: :string, description: "Provider code (e.g. PABC1)", required: true},
          starts_at: {
            type: :string,
            description: "Local date-time for the appointment start, no UTC offset (e.g. 2026-07-14T14:00:00)",
            required: true
          },
          duration_minutes: {type: :integer, description: "Appointment length in minutes. Omit for the default (60)."}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument
      # rubocop:disable Metrics/MethodLength
      def call(context:, customer_code:, provider_code:, starts_at:, duration_minutes: nil)
        customer = Customer::Record.find_by_hashid(customer_code, skip_invalid: true)
        return Failure[:tool_error, "no customer found for code '#{customer_code}'"] unless customer

        provider = Provider::Profile.find_by(code: provider_code)
        return Failure[:tool_error, "no provider found for code '#{provider_code}'"] unless provider

        parsed_starts_at = parse_datetime(starts_at)
        return Failure[:tool_error, "'#{starts_at}' is not a valid ISO8601 date-time"] unless parsed_starts_at

        event = Calendar::Event.book!(
          customer:,
          provider:,
          starts_at: parsed_starts_at,
          ends_at: duration_minutes ? parsed_starts_at + duration_minutes.minutes : nil
        )
        broadcast_customer(customer)
        broadcast_provider(provider)
        broadcast_booking(event)

        Success(
          {
            booking_code: event.hashid,
            customer_code: customer.code,
            provider_code: provider.code,
            starts_at: event.starts_at.iso8601,
            ends_at: event.ends_at.iso8601,
            summary: "Booked #{customer.full_name} with #{provider.full_name} for #{event.schedule}"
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
