# frozen_string_literal: true

module Assistant
  module Tools
    class FindActiveSession < RubyLLM::Tool
      description "Return the customer's active in-session event, if any. " \
                  "Use before finish_session to look up the event_code."
      param :customer_code, type: :string, required: true, desc: "Customer code (e.g. C-ABC1)"

      def self.read? = true

      def self.write? = false

      def execute(customer_code:)
        customer = Customer::Record.find_by(code: customer_code)
        return {error: "customer_not_found"} unless customer

        event = Calendar::Event.status_in_session.where(customer: customer).first
        return {error: "no_active_session"} unless event

        {
          event_code: event.hashid,
          provider_code: event.owner.respond_to?(:code) ? event.owner.code : nil,
          provider_name: event.owner.respond_to?(:full_name) ? event.owner.full_name : nil,
          started_at: event.starts_at.iso8601,
          service_names: extract_service_names(event)
        }.compact
      end

      private

      def extract_service_names(event)
        return [] unless event.respond_to?(:services)

        event.services.map(&:name)
      rescue
        []
      end
    end
  end
end
