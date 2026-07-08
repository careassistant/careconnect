# frozen_string_literal: true

module ReAct
  module Tools
    class StartQueuedSession < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts
      include SessionHelpers
      include CashierRequired

      def name = "start_queued_session"

      def description
        "Promote a queued (upcoming) session to in_session and open its order. " \
          "Use after queue_customer once the chosen provider is available."
      end

      def confirmable? = true

      def schema
        {
          session_code: {
            type: :string,
            description: "Code of the upcoming queued session (e.g. Qabc123)",
            required: true
          },
          provider_code: {
            type: :string,
            description: "Provider who will serve this session. Omit to use the provider " \
                         "the customer is already queued under."
          },
          service_codes: {type: :array, description: "Service codes (at least 1)", required: true}
        }
      end

      def confirmation_message(args)
        event = find_event(args["session_code"])
        return super unless event

        _failure, provider = resolve_provider(event, args["provider_code"])
        services           = Catalog::Service.where(code: Array(args["service_codes"])).pluck(:name)
        return super unless provider && services.any?

        Calendar::Event.t(
          :start_confirmation,
          customer: event.customer.full_name,
          provider: provider.full_name,
          services: services.join(", ")
        )
      end

      # Deliberately does NOT preflight the busy-provider check: busy is live
      # state that can change between park and approve (and queuing behind a
      # busy provider after a failed approve is the intended fallback), unlike
      # a code that resolves to nothing — that can only be arg garbage.
      def preflight(args)
        event = find_event(args["session_code"])
        return "no queued session found for code '#{args["session_code"]}'" unless event
        return "session '#{args["session_code"]}' is #{event.status}, not queued" unless event.status_upcoming?

        provider_failure, _provider = resolve_provider(event, args["provider_code"])
        return provider_failure.failure.last if provider_failure

        codes   = Array(args["service_codes"])
        missing = codes - Catalog::Service.where(code: codes).pluck(:code)
        "no service found for code(s): #{missing.join(", ")}" if missing.any?
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      # rubocop:disable Metrics/MethodLength
      def call(context:, session_code:, service_codes:, provider_code: nil)
        event = find_event(session_code)
        return Failure[:tool_error, "no queued session found for code '#{session_code}'"] unless event
        unless event.status_upcoming?
          return Failure[:tool_error, "session '#{session_code}' is #{event.status}, not queued"]
        end

        provider_failure, provider = resolve_provider(event, provider_code)
        return provider_failure if provider_failure

        services = Catalog::Service.where(code: service_codes)
        missing  = service_codes - services.pluck(:code)
        return Failure[:tool_error, "no service found for code(s): #{missing.join(", ")}"] if missing.any?

        if (busy = busy_event_for(provider, exclude: event))
          return Failure[:tool_error, "provider '#{provider.code}' is already serving session '#{busy.hashid}'"]
        end

        result = Assistant::SessionOrchestrator.start_from_queue!(event:, provider:, services: services.to_a)
        broadcast_customer(result[:customer])
        broadcast_session(result[:event])
        broadcast_provider(provider)
        broadcast_order(result[:order])

        Success(
          {
            session_code: result[:event].hashid,
            order_code: result[:order].hashid,
            summary: "Session #{result[:event].hashid} started: #{result[:customer].full_name} " \
                     "with #{provider.full_name} (#{services.map(&:name).join(", ")})"
          }
        )
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Metrics/MethodLength
      # rubocop:enable Lint/UnusedMethodArgument

      private

      # Returns a [failure_or_nil, provider_or_nil] pair — first non-nil element wins.
      def resolve_provider(event, provider_code)
        if provider_code.present?
          provider = Provider::Profile.find_by(code: provider_code)
          return [Failure[:tool_error, "no provider found for code '#{provider_code}'"], nil] unless provider

          return [nil, provider]
        end

        return [nil, event.owner] if event.owner.is_a?(Provider::Profile)

        [Failure[:tool_error, "no provider_code given and this queue entry has no specific provider"], nil]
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
