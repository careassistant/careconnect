# frozen_string_literal: true

module Assistant
  module Tools
    class FindService < RubyLLM::Tool
      description "Look up bookable services by name. Returns price details."
      param :query,
        type: :string,
        required: true,
        desc: "service name fragment or code"

      def self.read? = true

      def self.write? = false

      def execute(query:)
        records = Catalog::Service.hybrid_search(query, match: "name", limit: 5)
        return {error: "no_matches"} if records.empty?

        {matches: records.map { |s| payload(s) }}
      end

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
