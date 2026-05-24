# frozen_string_literal: true

module Assistant
  class Broadcaster < ActiveSupport::CurrentAttributes
    attribute :customers, default: []
    attribute :providers, default: []
    attribute :sessions, default: []
    attribute :orders, default: []
    attribute :current_tenat, default: [ ]

    def push
      broadcast(
        build_json(
          orders.select(&:persisted?),
          customers.select(&:persisted?),
          providers.select(&:persisted?)
        )
      )
    end

    private

    def build_json(persisted_orders, persisted_customers, persisted_providers)
      Jbuilder.new do |json|
        json.orders persisted_orders.map(&:to_string_hash_chat) if persisted_orders.any?
        json.customers persisted_customers.map(&:to_string_hash_chat) if persisted_customers.any?
        if persisted_providers.any?
          json.providers Provider.available_today.map(&:to_string_hash_chat)
        end
      end.attributes!.with_indifferent_access
    end

    def broadcast(message)
      return unless message.compact.present?

      ChatChannel.broadcast_to(Organization.current, message)
    end
  end
end
