# frozen_string_literal: true

module Assistant
  class BookingAgent
    module Tools
      class CancelBooking < Assistant::Tools::Base
        description "Cancel a customer's future booking. ALWAYS confirm with the user."
        param :booking_code, type: :string, required: true, desc: "Booking code (e.g. Qabc123)"

        def self.read?    = false
        def self.write?   = true
        def self.trusted? = false

        def execute(booking_code:)
          event = find_booking(booking_code)
          return {error: "not_found"} unless event
          return {error: "not_cancellable", current_status: event.status.to_s} unless event.status_tentative?

          event.status_cancelled!
          broadcast_customers event.customer if event.customer
          broadcast_providers event.owner if event.owner.is_a?(Provider::Profile)

          {
            booking_code: event.hashid,
            customer_code: event.customer_code,
            summary: "Cancelled #{event.customer_full_name}'s booking for #{event.schedule}"
          }
        end

        private

        def find_booking(booking_code)
          result = Calendar::Event.find_by_hashid(booking_code)
          result.is_a?(Array) ? nil : result
        rescue ActiveRecord::RecordNotFound, Hashids::InputError
          nil
        end
      end
    end
  end
end
