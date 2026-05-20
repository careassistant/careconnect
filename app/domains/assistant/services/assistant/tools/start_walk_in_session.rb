# frozen_string_literal: true

module Assistant
  module Tools
    class StartWalkInSession < RubyLLM::Tool
      description "Start an in-progress walk-in session: assigns customer to provider, " \
                  "creates the Calendar event, opens the Commerce order with the services."
      param :customer_id, type: :integer, required: true
      param :provider_id, type: :integer, required: true
      param :service_codes,
        type: :array,
        required: true,
        desc: "Catalog::Service codes (>=1 string code)"

      def self.read? = false

      def self.write? = true

      def execute(customer_id:, provider_id:, service_codes:)
        customer = Customer::Record.find_by(id: customer_id)
        return {error: "customer_not_found"} unless customer

        provider = Provider::Profile.find_by(id: provider_id)
        return {error: "provider_not_found"} unless provider

        services = Catalog::Service.where(code: service_codes)
        missing  = service_codes - services.pluck(:code)
        return {error: "service_unavailable", codes: missing} if missing.any?

        result = Assistant::SessionOrchestrator.start!(
          customer: customer, provider: provider, services: services.to_a
        )

        event = result[:event]
        order = result[:order]

        {
          event_id: event.id,
          event_code: event.hashid,
          order_code: order.hashid,
          summary: "Walk-in started: #{customer.full_name} with #{provider.full_name} " \
                   "(#{services.map(&:name).join(", ")})"
        }
      end
    end
  end
end
