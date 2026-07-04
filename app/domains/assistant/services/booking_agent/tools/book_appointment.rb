# frozen_string_literal: true

module Assistant
  class BookingAgent
    module Tools
      # Tool to schedule a future appointment for a customer with a provider.
      class BookAppointment < Assistant::Tools::Base
        description "Schedule a future appointment for a customer with a provider " \
                    "(not today's walk-in queue). Reports back a conflict reason if the " \
                    "time is unavailable so a different time can be proposed."
        param :customer_code, type: :string, required: true, desc: "Customer code (e.g. CABC1)"
        param :provider_code, type: :string, required: true, desc: "Provider code (e.g. PABC1)"
        param :starts_at,
          type: :string,
          required: true,
          desc: "ISO8601 date-time for the appointment start (e.g. 2026-07-14T14:00:00+08:00)"
        param :duration_minutes,
          type: :integer,
          required: false,
          desc: "Appointment length in minutes. Omit for the default (60)."

        def self.read?    = false
        def self.write?   = true
        def self.trusted? = true

        def execute(customer_code:, provider_code:, starts_at:, duration_minutes: nil)
          customer = find_customer_code(customer_code)
          return {error: "not_found"} unless customer

          provider = Provider::Profile.find_by(code: provider_code)
          return {error: "provider_not_found"} unless provider

          parsed_starts_at = parse_datetime(starts_at)
          return {error: "invalid_datetime"} unless parsed_starts_at

          event = Calendar::Event.book!(
            customer: customer,
            provider: provider,
            starts_at: parsed_starts_at,
            ends_at: duration_minutes ? parsed_starts_at + duration_minutes.minutes : nil
          )

          broadcast_customers customer
          broadcast_providers provider

          {
            booking_code: event.hashid,
            customer_code: customer.code,
            provider_code: provider.code,
            starts_at: event.starts_at.iso8601,
            ends_at: event.ends_at.iso8601,
            summary: "Booked #{customer.full_name} with #{provider.full_name} for #{event.schedule}"
          }
        rescue ActiveRecord::RecordInvalid => e
          {error: "invalid", message: e.message}
        end

        private

        def parse_datetime(value)
          Time.zone.parse(value)
        rescue ArgumentError, TypeError
          nil
        end
      end
    end
  end
end
