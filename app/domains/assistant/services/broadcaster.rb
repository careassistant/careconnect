# frozen_string_literal: true

module Assistant
  class Broadcaster < ActiveSupport::CurrentAttributes
    attribute :customers, default: []
    attribute :providers, default: []
    attribute :sessions, default: []
    attribute :orders, default: []

    def push
      broadcast(
        build_json(
          orders.select(&:persisted?),
          customers.select(&:persisted?),
          providers.select(&:persisted?),
          sessions.select(&:persisted?)
        )
      )
    end

    private

    def build_json(persisted_orders, persisted_customers, persisted_providers, persisted_sessions)
      Jbuilder.new do |json|
        if persisted_orders.any?
          json.orders persisted_orders.map(&:to_string_hash_chat)
          json.cashier Commerce::Cashier.current_for(Current.account)&.to_string_hash_chat
        end

        json.customers persisted_customers.map(&:to_string_hash_chat) if persisted_customers.any?

        json.providers Provider.available_today.map(&:to_string_hash_chat) if persisted_providers.any?

        json.sessions persisted_sessions.map(&:to_string_hash_chat) if persisted_sessions.any?

      end.attributes!.with_indifferent_access
    end

    def broadcast(message)
      return if message.compact.blank?

      ChatChannel.broadcast_to(Organization.current, message)
    end
  end
end
