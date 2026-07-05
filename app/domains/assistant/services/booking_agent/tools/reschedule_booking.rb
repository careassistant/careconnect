# frozen_string_literal: true

module Assistant
  class BookingAgent
    module Tools
      class RescheduleBooking < Assistant::Tools::Base
        description "Move an existing booking to a new date/time. Re-checks availability " \
                    "at the new time. ALWAYS confirm with the user."
        param :booking_code, type: :string, required: true, desc: "Booking code (e.g. Qabc123)"
        param :starts_at,
          type: :string,
          required: true,
          desc: "New ISO8601 date-time for the appointment (e.g. 2026-07-15T10:00:00+08:00)"
        param :duration_minutes,
          type: :integer,
          required: false,
          desc: "New appointment length in minutes. Omit to keep the current duration."

        def self.read?    = false
        def self.write?   = true
        def self.trusted? = false

        def execute(booking_code:, starts_at:, duration_minutes: nil)
          event = find_booking(booking_code)
          return {error: "not_found"} unless event
          return {error: "not_reschedulable", current_status: event.status.to_s} unless event.status_tentative?

          parsed_starts_at = parse_datetime(starts_at)
          return {error: "invalid_datetime"} unless parsed_starts_at

          new_duration_minutes = duration_minutes || (event.duration / 60)
          event.starts_at      = parsed_starts_at
          event.ends_at        = parsed_starts_at + new_duration_minutes.minutes
          event.save!(context: :book)

          broadcast_customers event.customer if event.customer
          broadcast_providers event.owner if event.owner.is_a?(Provider::Profile)

          {
            booking_code: event.hashid,
            starts_at: event.starts_at.iso8601,
            ends_at: event.ends_at.iso8601,
            summary: "Rescheduled #{event.customer_full_name}'s booking to #{event.schedule}"
          }
        rescue ActiveRecord::RecordInvalid => e
          {error: "invalid", message: e.message}
        end

        private

        def find_booking(booking_code)
          result = Calendar::Event.find_by_hashid(booking_code)
          result.is_a?(Array) ? nil : result
        rescue ActiveRecord::RecordNotFound, Hashids::InputError
          nil
        end

        def parse_datetime(value)
          Time.zone.parse(value)
        rescue ArgumentError, TypeError
          nil
        end
      end
    end
  end
end
