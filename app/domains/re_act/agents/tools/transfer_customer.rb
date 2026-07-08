# frozen_string_literal: true

module ReAct
  module Tools
    class TransferCustomer < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts
      include SessionHelpers

      def name = "transfer_customer"

      def description
        "Move a queued customer to a different provider (or to the generic line). " \
          "Pass provider_code=\"generic\" to move to the any-provider queue."
      end

      def schema
        {
          customer_code: {type: :string, description: "Customer code", required: true},
          provider_code: {
            type: :string,
            description: "New provider code, or \"generic\" to move to the any-provider line",
            required: true
          },
          session_code: {
            type: :string,
            description: "Queue session code. Disambiguates when the customer is in more than one " \
                         "queue; omit to transfer the oldest entry."
          }
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, customer_code:, provider_code:, session_code: nil)
        customer = Customer::Record.find_by_hashid(customer_code, skip_invalid: true)
        return Failure[:tool_error, "no customer found for code '#{customer_code}'"] unless customer

        event = upcoming_event_for(customer, session_code)
        return Failure[:tool_error, "customer '#{customer_code}' is not queued"] unless event

        owner_failure, new_owner = resolve_owner(provider_code)
        return owner_failure if owner_failure
        return Failure[:tool_error, "customer is already assigned to that provider"] if event.owner == new_owner

        old_owner = event.owner
        event.update!(owner: new_owner)
        broadcast_transfer(event, customer, old_owner, new_owner)

        Success(
          {
            session_code: event.hashid,
            customer_code: customer.code,
            from_provider_code: old_owner.is_a?(Provider::Profile) ? old_owner.code : nil,
            to_provider_code: new_owner.is_a?(Provider::Profile) ? new_owner.code : nil,
            summary: "#{customer.full_name} transferred to #{provider_label(new_owner)}"
          }.compact
        )
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def upcoming_event_for(customer, session_code)
        return Calendar::Event.status_upcoming.where(customer:).order(:starts_at).first if session_code.blank?

        event = find_event(session_code)
        return nil unless event&.status_upcoming? && event.customer == customer

        event
      end

      # Returns a [failure_or_nil, owner_or_nil] pair — first non-nil element wins.
      def resolve_owner(provider_code)
        return [nil, Organization.current] if provider_code == "generic"

        provider = Provider::Profile.find_by(code: provider_code)
        return [Failure[:tool_error, "no provider found for code '#{provider_code}'"], nil] unless provider

        if provider.unavailable_on?(Date.current)
          return [Failure[:tool_error, "provider '#{provider.code}' is unavailable today"], nil]
        end

        [nil, provider]
      end

      def broadcast_transfer(event, customer, old_owner, new_owner)
        broadcast_session(event)
        broadcast_customer(customer)
        broadcast_provider(old_owner) if old_owner.is_a?(Provider::Profile)
        broadcast_provider(new_owner) if new_owner.is_a?(Provider::Profile)
      end

      def provider_label(owner)
        return "the generic queue" unless owner.is_a?(Provider::Profile)

        "#{owner.full_name} (#{owner.code})"
      end
    end
  end
end
