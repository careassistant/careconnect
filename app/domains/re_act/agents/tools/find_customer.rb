# frozen_string_literal: true

module ReAct
  module Tools
    class FindCustomer < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "find_customer"

      def description
        "Look up customers by name, code, or phone. Returns up to 5 matches. Each match " \
          "includes: code, full_name, phone, email, and patronage (:regular = has email/phone " \
          "on file; :walkin = anonymous walk-in today, no contact info)."
      end

      def schema
        {query: {type: :string, description: "name fragment, code (e.g. CXYZ), or phone digits", required: true}}
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, query:)
        customers = (scope.hybrid_search(query, match: "name", limit: 8) + find_by_code(query)).compact
        return Failure[:tool_error, "no customer matches for '#{query}'"] if customers.empty?

        identified = customers.select(&:identified?)
        matches    = identified.any? ? identified : customers

        Success({matches: matches.first(5).map { |c| payload(c) }, truncated: customers.size > 5})
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def find_by_code(code)
        Array(scope.find_by_hashid(code, skip_invalid: true))
      rescue ActiveRecord::RecordNotFound
        [nil]
      end

      def scope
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
