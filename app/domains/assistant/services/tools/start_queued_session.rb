# frozen_string_literal: true

module Assistant
  module Tools
    class StartQueuedSession < Base
      description "Promote a queued (:upcoming) session to :in_session. " \
                  "Use after queue_customer when the chosen provider is available. " \
                  "Returns session_code, order_code, summary."

      param :session_code,
        type: :string,
        required: true,
        desc: "code of the :upcoming queued session to promote (e.g. Qabc123)"
      param :provider_code,
        type: :string,
        required: true,
        desc: "code of the provider who will serve this session (e.g. PABC1)"
      param :service_codes,
        type: :array,
        required: true,
        desc: "service codes (>=1)"

      def self.read?               = false
      def self.write?              = true
      def self.trusted?            = true
      def self.cashier_required?   = true

      # rubocop:disable Metrics/MethodLength
      def execute(session_code:, provider_code: nil, service_codes:)
        event = find_event(session_code)
        return {error: "not_found"} unless event

        unless event.status.to_s == "upcoming"
          return {error: "not_queued", current_status: event.status.to_s}
        end

        provider = resolve_provider(event, provider_code)
        return {error: "provider_not_found"} unless provider

        services = Catalog::Service.where(code: service_codes)
        missing  = service_codes - services.pluck(:code)
        return {error: "service_unavailable", codes: missing} if missing.any?

        if (busy = busy_event_for(provider, exclude: event))
          return {error: "provider_busy", current_session_code: busy.hashid}
        end

        result = Assistant::SessionOrchestrator.start_from_queue!(
          event: event, provider: provider, services: services.to_a
        )

        broadcast_customers event.customer
        broadcast_sessions event
        broadcast_providers provider
        broadcast_orders result[:order]

        {
          session_code: result[:event].hashid,
          order_code: result[:order].hashid,
          summary: "Session #{result[:event].hashid} started: " \
                   "#{event.customer.full_name} with #{provider.full_name} " \
                   "(#{services.map(&:name).join(", ")})"
        }
      rescue ActiveRecord::RecordInvalid => e
        {error: e.to_s}
      end
      # rubocop:enable Metrics/MethodLength

      private

      def resolve_provider(event, provider_code)
        return event.owner if provider_code.blank?

        Provider::Profile.find_by(code: provider_code)
      end

      def find_event(session_code)
        result = Calendar::Event.find_by_hashid(session_code)
        result.is_a?(Array) ? nil : result
      rescue ActiveRecord::RecordNotFound, ArgumentError
        nil
      end

      def busy_event_for(provider, exclude:)
        Calendar::Event.status_in_session
          .where(owner_type: "Provider::Profile", owner_id: provider.id)
          .where.not(id: exclude.id)
          .first
      end
    end
  end
end
