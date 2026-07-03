# frozen_string_literal: true

module Assistant
  module Tools
    class QueueCustomer < Base
      description "Add a customer to the waiting queue. If provider_code is given, " \
                  "queue under that provider's line; otherwise queue in the generic line."
      param :customer_code, type: :string, required: true, desc: "Customer code (e.g. CABC1)"
      param :provider_code,
        type: :string,
        required: false,
        desc: "If provided, customer joins this provider's queue. " \
              "Omit for a generic queue entry."

      def self.read?    = false
      def self.write?   = true
      def self.trusted? = true

      def execute(customer_code:, provider_code: nil)
        customer = find_customer_code(customer_code)
        return {error: "not_found"} unless customer

        owner = resolve_owner(provider_code)
        return {error: "provider_not_found"} if provider_code && owner.nil?

        if owner.is_a?(Provider::Profile) && owner.unavailable_on?(Date.current)
          return {error: "provider_unavailable", provider_code: owner.code}
        end

        if (existing = existing_queued_event_for(customer, owner))
          return already_queued_result(existing)
        end

        event = create_queue_event(customer, owner)

        {
          session_code: event.hashid,
          customer_code: customer.code,
          provider_code: provider_code ? owner.code : nil,
          queue_position: position_of(event),
          summary: "#{customer.full_name} queued at position #{position_of(event)}"
        }.compact
      rescue ActiveRecord::RecordInvalid => e
        {error: :invalid, message: e.to_s}
      rescue WorkingHours::InvalidConfiguration => e
        # From the working_hours gem's schedule math (NOT a RecordInvalid) —
        # otherwise escapes to the caller as an unmatchable generic failure.
        {error: :scheduling_conflict, message: e.message}
      end

      private

      def resolve_owner(provider_code)
        return Organization.current unless provider_code

        Provider::Profile.find_by(code: provider_code)
      end

      def existing_queued_event_for(customer, owner)
        Calendar::Event.status_upcoming
          .where(customer: customer, owner: owner)
          .order(:starts_at)
          .first
      end

      def already_queued_result(existing)
        {
          error: "already_queued",
          session_code: existing.hashid,
          queue_position: position_of(existing)
        }
      end

      def create_queue_event(customer, owner)
        event = Calendar::Event.new(
          customer: customer,
          owner: owner,
          starts_at: Time.zone.now
        )
        event.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
        event.save!(context: :queue)
        event
      ensure
        broadcast_sessions event
        broadcast_customers customer
      end

      def position_of(event)
        Calendar::Event.status_upcoming
          .where(
            owner_type: event.owner_type,
            owner_id: event.owner_id,
            list_date: event.list_date
          )
          .order(:starts_at)
          .pluck(:id).index(event.id).to_i + 1
      end
    end
  end
end
