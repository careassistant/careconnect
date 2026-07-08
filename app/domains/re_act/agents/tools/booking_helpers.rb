# frozen_string_literal: true

module ReAct
  module Tools
    # Shared by the three Calendar::Event-mutating tools (BookAppointment,
    # CancelBooking, RescheduleBooking) — extracted so the parse/lookup logic
    # has one source of truth across all three (design doc §3 revised).
    module BookingHelpers
      def parse_datetime(value)
        Time.zone.parse(value)
      rescue ArgumentError, TypeError
        nil
      end

      def find_booking(booking_code)
        result = Calendar::Event.find_by_hashid(booking_code)
        result.is_a?(Array) ? nil : result
      rescue ActiveRecord::RecordNotFound, Hashids::InputError
        nil
      end
    end
  end
end
