# frozen_string_literal: true

module Assistant
  module Tools
    class TransferCustomer < Base
      description "Move a queued customer to a different provider (or to the generic line). " \
                  "Pass provider_code=\"generic\" to move to the any-provider queue."
      param :customer_code,
        type: :string,
        required: true,
        desc: "Customer code (e.g. C-ABC1)"
      param :provider_code,
        type: :string,
        required: true,
        desc: "New provider code (e.g. P-XYZ), or \"generic\" to move to the any-provider line"

      def self.read?    = false
      def self.write?   = true
      def self.trusted? = true

      def execute(customer_code:, provider_code:)
        customer = Customer::Record.find_by(code: customer_code)
        return {error: "not_found"} unless customer

        event = upcoming_event_for(customer)
        return {error: "not_queued", customer_code: customer_code} unless event

        new_owner = resolve_owner(provider_code)
        return {error: "provider_not_found"} if provider_code != "generic" && new_owner.nil?

        if new_owner.is_a?(Provider::Profile) && new_owner.unavailable_on?(Date.current)
          return {error: "provider_unavailable", provider_code: new_owner.code}
        end

        return {error: "already_assigned"} if event.owner == new_owner

        old_owner = event.owner
        event.update!(owner: new_owner)
        broadcast_transfer(event, customer, old_owner, new_owner)

        {
          session_code: event.hashid,
          customer_code: customer.code,
          customer_name: customer.full_name,
          from_provider_code: old_owner.is_a?(Provider::Profile) ? old_owner.code : nil,
          to_provider_code: new_owner.is_a?(Provider::Profile) ? new_owner.code : nil,
          summary: "#{customer.full_name} transferred to #{provider_label(new_owner)}"
        }.compact
      end

      private

      def upcoming_event_for(customer)
        Calendar::Event.status_upcoming.where(customer: customer).order(:starts_at).first
      end

      def resolve_owner(provider_code)
        return Organization.current if provider_code == "generic"

        Provider::Profile.find_by(code: provider_code)
      end

      def broadcast_transfer(event, customer, old_owner, new_owner)
        broadcast_sessions event
        broadcast_customers customer
        broadcast_providers old_owner if old_owner.is_a?(Provider::Profile)
        broadcast_providers new_owner if new_owner.is_a?(Provider::Profile)
      end

      def provider_label(owner)
        return "generic queue" unless owner.is_a?(Provider::Profile)

        "#{owner.name} (#{owner.code})"
      end
    end
  end
end
