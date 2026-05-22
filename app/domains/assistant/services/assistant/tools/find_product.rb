# frozen_string_literal: true

module Assistant
  module Tools
    class FindProduct < RubyLLM::Tool
      description "Look up available catalog products by name, code, or SKU. " \
                  "Returns up to 5 matches with pricing details."
      param :query,
        type: :string,
        required: true,
        desc: "product name fragment, code (e.g. PRD-GEL), or SKU"

      def self.read? = true

      def self.write? = false

      def execute(query:)
        records   = Catalog::Product.hybrid_search(query, match: "name", limit: 6)
        available = records.select(&:available?)
        return {error: "no_matches"} if available.empty?

        {matches: available.first(5).map { |p| payload(p) }}
      end

      private

      def payload(product)
        {
          code: product.code,
          name: product.name,
          sku: product.sku,
          price_cents: product.price_cents,
          currency: product.price_currency
        }
      end
    end
  end
end
