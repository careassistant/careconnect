# frozen_string_literal: true

module Assistant
  module Tools
    class QueueCustomer < RubyLLM::Tool
      description "Add a customer to the waiting queue. If provider_id is given, " \
                  "queue under that provider's line; otherwise queue in the generic line."
      param :customer_id, type: :integer, required: true, desc: "Customer::Record id"
      param :provider_id,
        type: :integer,
        required: false,
        desc: "If provided, customer joins this provider's queue. " \
              "Omit for a generic queue entry."

      def self.read? = false

      def self.write? = true

      def execute(customer_id:, provider_id: nil)
        customer = Customer::Record.find_by(id: customer_id)
        return {error: "not_found"} unless customer

        owner = resolve_owner(provider_id)
        return {error: "provider_not_found"} if provider_id && owner.nil?

        if (existing = existing_queued_event_for(customer, owner))
          return {
            error: "already_queued",
            queue_position: position_of(existing)
          }
        end

        event = create_queue_event(customer, owner)

        {
          event_id: event.id,
          customer_code: customer.code,
          provider_code: provider_id ? owner.code : nil,
          queue_position: position_of(event),
          summary: "#{customer.full_name} queued at position #{position_of(event)}"
        }.compact
      end

      private

      def resolve_owner(provider_id)
        return Organization.current unless provider_id

        Provider::Profile.find_by(id: provider_id)
      end

      def existing_queued_event_for(customer, owner)
        Calendar::Event.status_upcoming
          .where(customer: customer, owner: owner)
          .order(:starts_at)
          .first
      end

      # Queue entries are owned by either a specific Provider::Profile (when
      # provider_id is given) or the current Organization for a generic queue
      # entry. Saved with context: :queue to engage queue-specific validations
      # and skip schedule-availability checks.
      def create_queue_event(customer, owner)
        event = Calendar::Event.new(
          customer: customer,
          owner: owner,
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
