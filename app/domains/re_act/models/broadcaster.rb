# frozen_string_literal: true

module ReAct
  # Per-turn UI buffer for the ReAct stack (the Assistant stack keeps its own
  # Assistant::Broadcaster). Tools accumulate touched records here via
  # ReAct::Tools::Broadcasts; the host flushes with `push` — per turn from
  # ReAct::ChatJob's on_turn listener, or once at run end from
  # ReAct::AgentRunJob. `push` drains the buffer so each turn emits only its
  # own deltas.
  class Broadcaster < ActiveSupport::CurrentAttributes
    attribute :customers, default: []
    attribute :providers, default: []
    attribute :sessions, default: []
    attribute :orders, default: []
    attribute :bookings, default: []

    def push
      broadcast(
        build_json(
          orders.select(&:persisted?),
          customers.select(&:persisted?),
          providers.select(&:persisted?),
          sessions.select(&:persisted?),
          bookings.select(&:persisted?)
        )
      )
    ensure
      reset
    end

    private

    def build_json(persisted_orders, persisted_customers, persisted_providers, persisted_sessions, persisted_bookings)
      Jbuilder.new do |json|
        build_orders_json(json, persisted_orders)
        build_customers_json(json, persisted_customers)
        build_providers_json(json, persisted_providers)
        build_sessions_json(json, persisted_sessions)
        build_bookings_json(json, persisted_bookings)
      end.attributes!.with_indifferent_access
    end

    def build_orders_json(json, persisted_orders)
      return unless persisted_orders.any?

      json.orders persisted_orders.map(&:to_string_hash_chat)
      json.cashier Commerce::Cashier.current_for(Current.account)&.to_string_hash_chat
    end

    def build_customers_json(json, persisted_customers)
      json.customers persisted_customers.map(&:to_string_hash_chat) if persisted_customers.any?
    end

    def build_providers_json(json, persisted_providers)
      json.providers Provider.available_today.map(&:to_string_hash_chat) if persisted_providers.any?
    end

    def build_sessions_json(json, persisted_sessions)
      json.sessions persisted_sessions.map(&:to_string_hash_chat) if persisted_sessions.any?
    end

    def build_bookings_json(json, persisted_bookings)
      json.bookings persisted_bookings.map(&:to_string_hash_booking) if persisted_bookings.any?
    end

    def broadcast(message)
      return if message.compact.blank?

      Assistant::ChatChannel.broadcast_to(Organization.current, message)
    end
  end
end
