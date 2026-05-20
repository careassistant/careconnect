# frozen_string_literal: true

module Assistant
  module Tools
    class QueueCustomer < RubyLLM::Tool
      description "Add a customer to the waiting queue."
      param :customer_id, type: :integer, required: true, desc: "Customer::Record id"

      def self.read? = false

      def self.write? = true

      def execute(customer_id:)
        customer = Customer::Record.find_by(id: customer_id)
        return {error: "not_found"} unless customer

        if (existing = existing_queued_event_for(customer))
          return {
            error: "already_queued",
            queue_position: position_of(existing)
          }
        end

        event = create_queue_event(customer)

        {
          customer_code: customer.code,
          queue_position: position_of(event),
          summary: "#{customer.full_name} queued at position #{position_of(event)}"
        }
      end

      private

      def existing_queued_event_for(customer)
        Calendar::Event.status_upcoming.where(customer: customer).order(:starts_at).first
      end

      # Queue entries have no assigned provider yet — owner is the Organization,
      # matching the calendar_event factory default. Saved with context: :queue
      # to engage queue-specific validations and skip schedule-availability checks.
      def create_queue_event(customer)
        event = Calendar::Event.new(
          customer: customer,
          owner: Organization.current,
          starts_at: Time.zone.now
        )
        event.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
        event.save!(context: :queue)
        event
      end

      def position_of(event)
        Calendar::Event.status_upcoming.order(:starts_at).pluck(:id).index(event.id).to_i + 1
      end
    end
  end
end
