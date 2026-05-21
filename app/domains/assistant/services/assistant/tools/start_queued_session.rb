# frozen_string_literal: true

module Assistant
  module Tools
    class StartQueuedSession < RubyLLM::Tool
      description "Promote a queued (:upcoming) Calendar::Event to :in_session. " \
                  "Use after queue_customer when the chosen provider is available. " \
                  "Returns event_code, order_code, summary."

      param :event_id,
        type: :integer,
        required: true,
        desc: "id of the :upcoming Calendar::Event to promote"
      param :provider_id,
        type: :integer,
        required: true,
        desc: "provider who will serve this session (may differ from queue's original owner)"
      param :service_codes,
        type: :array,
        required: true,
        desc: "service codes (>=1)"

      def self.read?  = false
      def self.write? = true

      def execute(event_id:, provider_id:, service_codes:)
        event = Calendar::Event.find_by(id: event_id)
        return {error: "not_found"} unless event
        unless event.status.to_s == "upcoming"
          return {error: "not_queued", current_status: event.status.to_s}
        end

        provider = Provider::Profile.find_by(id: provider_id)
        return {error: "provider_not_found"} unless provider

        services = Catalog::Service.where(code: service_codes)
        missing  = service_codes - services.pluck(:code)
        return {error: "service_unavailable", codes: missing} if missing.any?

        if (busy = busy_event_for(provider, exclude: event))
          return {error: "provider_busy", current_event_code: busy.hashid}
        end

        result = Assistant::SessionOrchestrator.start_from_queue!(
          event: event, provider: provider, services: services.to_a
        )

        {
          event_id: result[:event].id,
          event_code: result[:event].hashid,
          order_code: result[:order].hashid,
          summary: "Session #{result[:event].hashid} started: " \
                   "#{event.customer.full_name} with #{provider.full_name} " \
                   "(#{services.map(&:name).join(", ")})"
        }
      end

      private

      def busy_event_for(provider, exclude:)
        Calendar::Event.status_in_session
          .where(owner_type: "Provider::Profile", owner_id: provider.id)
          .where.not(id: exclude.id)
          .first
      end
    end
  end
end
