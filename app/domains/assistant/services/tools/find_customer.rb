# frozen_string_literal: true

module Assistant
  module Tools
    class FindCustomer < Base
      description "Look up customers by name, code, or phone. Returns up to 5 matches. " \
                  "Each match includes: code, full_name, phone, email, and patronage " \
                  "(:regular = has email/phone on file; :walkin = anonymous walk-in today, no contact info)."
      param :query,
        type: :string,
        required: true,
        desc: "name fragment, code (e.g. CXYZ), or phone digits"

      def self.read? = true

      def self.write? = false

      def execute(query:)
        customers = query_identified_customers_or_walkin_today.hybrid_search(query, match: "name", limit: 8)
        if customers.empty?
          return {
            error: "no_matches",
            suggestion: "Try a wider search or check spelling"
          }
        end

        identified_customers = customers.select(&:identified?)
        matches = identified_customers.any? ? identified_customers : customers

        {
          matches: matches.first(5).map { |c| payload(c) },
          truncated: customers.size > 5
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
          email: customer.email,
          patronage: customer.patronage
        }
      end
    end
  end
end
