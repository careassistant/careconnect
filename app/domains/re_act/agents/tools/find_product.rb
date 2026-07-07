# frozen_string_literal: true

module ReAct
  module Tools
    class FindProduct < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "find_product"
      def description = "Look up available catalog products by name, code, or SKU. Returns pricing details."

      def schema
        {query: {type: :string, description: "product name fragment, code, or SKU", required: true}}
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, query:)
        records   = Catalog::Product.hybrid_search(query, match: "name", limit: 6)
        available = records.select(&:available?)
        return Failure[:tool_error, "no product matches for '#{query}'"] if available.empty?

        Success({matches: available.first(5).map { |p| payload(p) }})
      end
      # rubocop:enable Lint/UnusedMethodArgument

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
