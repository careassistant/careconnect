# frozen_string_literal: true

module ReAct
  module Tools
    class QueueCustomer < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts

      def name = "queue_customer"

      def description
        "Add a customer to today's walk-in queue. If provider_code is given, queue under " \
          "that provider's line; otherwise queue in the generic line."
      end

      def schema
        {
          customer_code: {type: :string, description: "Customer code (e.g. CABC1)", required: true},
          provider_code: {
            type: :string,
            description: "If provided, customer joins this provider's queue. Omit for a generic queue entry."
          }
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      # rubocop:disable Metrics/MethodLength
      def call(context:, customer_code:, provider_code: nil)
        customer = Customer::Record.find_by_hashid(customer_code, skip_invalid: true)
        return Failure[:tool_error, "no customer found for code '#{customer_code}'"] unless customer

        owner = resolve_owner(provider_code)
        return Failure[:tool_error, "no provider found for code '#{provider_code}'"] if provider_code && owner.nil?

        if owner.is_a?(Provider::Profile) && owner.unavailable_on?(Date.current)
          return Failure[:tool_error, "provider '#{owner.code}' is unavailable today"]
        end

        if (existing = existing_queued_event_for(customer, owner))
          return already_queued_failure(existing)
        end

        event = Calendar::Event.enqueue!(customer:, provider: owner)
        broadcast_customer(customer)
        broadcast_session(event)
        broadcast_provider(owner) if owner.is_a?(Provider::Profile)

        Success(
          {
            session_code: event.hashid,
            customer_code: customer.code,
            provider_code: owner.is_a?(Provider::Profile) ? owner.code : nil,
            queue_position: position_of(event),
            summary: "#{customer.full_name} queued at position #{position_of(event)}"
          }.compact
        )
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      rescue WorkingHours::InvalidConfiguration => e
        # From the working_hours gem's schedule math (NOT a RecordInvalid) — otherwise
        # escapes to the caller as an unmatchable generic failure.
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Metrics/MethodLength
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def resolve_owner(provider_code)
        return Organization.current unless provider_code

        Provider::Profile.find_by(code: provider_code)
      end

      def existing_queued_event_for(customer, owner)
        Calendar::Event.status_upcoming
          .where(customer:, owner:)
          .order(:starts_at)
          .first
      end

      def already_queued_failure(existing)
        Failure[
          :tool_error,
          "customer is already queued (session '#{existing.hashid}', position #{position_of(existing)})"
        ]
      end

      def position_of(event)
        Calendar::Event.status_upcoming
          .where(owner_type: event.owner_type, owner_id: event.owner_id, list_date: event.list_date)
          .order(:starts_at)
          .pluck(:id).index(event.id).to_i + 1
      end
    end
  end
end
