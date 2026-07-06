# frozen_string_literal: true

module ReAct
  module Tools
    class FindService < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "find_service"
      def description = "Look up bookable services by name. Returns price details."

      def schema
        {query: {type: :string, description: "service name fragment or code", required: true}}
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, query:)
        records = Catalog::Service.hybrid_search(query, match: "name", limit: 5)
        return Failure[:tool_error, "no service matches for '#{query}'"] if records.empty?

        Success({matches: records.map { |s| payload(s) }})
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def payload(service)
        {
          id: service.id,
          code: service.code,
          name: service.name,
          price_cents: service.price_cents,
          currency: service.price_currency
        }
      end
    end
  end
end
