# frozen_string_literal: true

module Assistant
  module Tools
    class FinishSession < RubyLLM::Tool
      description "Mark an in-progress session as completed and close its order."
      param :event_id, type: :integer, required: true

      def self.read? = false

      def self.write? = true

      def execute(event_id:)
        event = Calendar::Event.find_by(id: event_id)
        return {error: "not_found"} unless event

        unless event.status.to_s == "in_session"
          return {error: "not_in_session", current_status: event.status.to_s}
        end

        result         = Assistant::SessionOrchestrator.finish!(event: event)
        finished_event = result[:event]
        finished_order = result[:order]

        {
          event_code: finished_event.hashid,
          order_code: finished_order&.hashid,
          total_cents: finished_order&.total_cents,
          summary: "Session #{finished_event.hashid} finished" \
                   "#{finished_order ? ", order #{finished_order.hashid} closed" : ""}"
        }.compact
      end
    end
  end
end
