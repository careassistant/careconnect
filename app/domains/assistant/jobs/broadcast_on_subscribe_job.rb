# frozen_string_literal: true

module Assistant
  class BroadcastOnSubscribeJob < BaseJob
    def perform
      broadcast_to(
        current_tenant,
        careapp_context
      )
    end

    def careapp_context
      Jbuilder.new do |json|
        json.catalog_products Catalog::Product.available.map(&:to_string_hash_chat)
        json.catalog_services Catalog::Service.available.map(&:to_string_hash_chat)
        json.providers Provider.available_today.map(&:to_string_hash_chat)
        json.customers Customer.query_customers_today.map(&:to_string_hash_chat)
        json.orders Commerce.query_orders_today.map(&:to_string_hash_chat)
        json.bookings Calendar::Event.booking_panel.where(starts_at: ..90.days.from_now).map(&:to_string_hash_booking)
        json.currency Organization.current&.currency
        json.cashier Commerce::Cashier.current_for(Current.account)&.to_string_hash_chat
        json.account Current.account&.to_string_hash_chat
      end.attributes!.with_indifferent_access
    end
  end
end
