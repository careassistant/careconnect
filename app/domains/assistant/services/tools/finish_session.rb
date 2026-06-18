# frozen_string_literal: true

module Assistant
  module Tools
    class FinishSession < Base
      description "Mark an in-progress session as completed and close its order."
      param :session_code, type: :string, required: true, desc: "Session code (e.g. Qabc123)"

      def self.read?               = false
      def self.write?              = true
      def self.trusted?            = false
      def self.cashier_required?   = true

      def execute(session_code:)
        event = find_event(session_code)
        return {error: "not_found"} unless event

        unless event.status.to_s == "in_session"
          return {error: "not_in_session", current_status: event.status.to_s}
        end

        result         = Assistant::SessionOrchestrator.finish!(event: event)
        finished_event = result[:event]
        finished_order = result[:order]

        broadcast_customers result[:customer]
        broadcast_sessions result[:event]
        broadcast_orders result[:order]
        broadcast_providers result[:provider]

        {
          session_code: finished_event.hashid,
          order_code: finished_order&.hashid,
          total_cents: finished_order&.total_cents,
          summary: "Session #{finished_event.hashid} finished" \
                   "#{finished_order ? ", order #{finished_order.hashid} closed" : ""}"
        }.compact
      rescue ActiveRecord::RecordInvalid => e
        {error: e.to_s}
      end

      private

      def find_event(session_code)
        result = Calendar::Event.find_by_hashid(session_code)
        result.is_a?(Array) ? nil : result
      rescue ActiveRecord::RecordNotFound, Hashids::InputError
        nil
      end
    end
  end
end
