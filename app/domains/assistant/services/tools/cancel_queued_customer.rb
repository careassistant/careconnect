# frozen_string_literal: true

module Assistant
  module Tools
    class CancelQueuedCustomer < Base
      description "Remove a customer from the waiting queue by cancelling their queued session. " \
                  "Pass session_code to target a specific queue entry when the customer " \
                  "appears in multiple queues; omit to cancel the oldest entry."
      param :customer_code, type: :string, required: true, desc: "Customer code (e.g. C-ABC1)"
      param :session_code,
        type: :string,
        required: false,
        desc: "Queue session code (e.g. Qabc123). Disambiguates when the customer " \
              "is in more than one queue."

      def self.read?               = false
      def self.write?              = true
      def self.trusted?            = false
      def self.cashier_required?   = true

      def execute(customer_code:, session_code: nil)
        customer = Customer::Record.find_by(code: customer_code)
        return {error: "not_found"} unless customer

        event = queued_event_for(customer, session_code)
        return {error: "not_queued", customer_code: customer_code} unless event

        event.status_cancelled!

        broadcast_sessions event
        broadcast_customers customer

        {
          session_code: event.hashid,
          customer_code: customer.code,
          customer_name: customer.full_name,
          summary: "#{customer.full_name} removed from queue"
        }
      end

      private

      def queued_event_for(customer, session_code)
        scope = Calendar::Event.status_upcoming.where(customer: customer)
        if session_code.present?
          event = Calendar::Event.find_by_hashid(session_code)
          return nil unless event&.status_upcoming? && event.customer == customer

          event
        else
          scope.order(:starts_at).first
        end
      end
    end
  end
end
