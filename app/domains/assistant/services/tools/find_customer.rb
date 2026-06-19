# frozen_string_literal: true

module Assistant
  module Tools
    class FindCustomer < Base
      description "Look up customers by name, code, or phone. Returns up to 5 matches."
      param :query,
        type: :string,
        required: true,
        desc: "name fragment, code (e.g. C-XYZ), or phone digits"

      def self.read? = true

      def self.write? = false

      def execute(query:)
        records = query_identified_customers_or_walkin_today.hybrid_search(query, match: "name", limit: 8)
        if records.empty?
          return {
            error: "no_matches",
            suggestion: "Try a wider search or check spelling"
          }
        end

        {
          matches: records.first(5).map { |c| payload(c) },
          truncated: records.size > 5
        }
      end

      private

      def query_identified_customers_or_walkin_today
        Customer::Record.identified.or(Customer::Record.anonymous.today)
      end

      def payload(customer)
        {
          id: customer.id,
          code: customer.code,
          full_name: customer.full_name,
          phone: customer.msisdn,
          email: customer.email
        }
      end
    end
  end
end
