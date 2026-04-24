# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    class WaitingList < Base
      description "Show today's waiting list of queued #{Customer.t(:term)} records. " \
                  "Optionally filter by #{Customer.t(:code)} or #{Customer.t(:full_name)}."

      param :customer_code, desc: "Filter by #{Customer.t(:code)} to find a specific queued #{Customer.t(:term)}", required: false
      param :customer_name, desc: "Filter by #{Customer.t(:full_name)} to search queued #{Customer.t(:term)} records", required: false

      def execute(customer_name: nil, customer_code: nil)
        customer = Customer::Record.browse.search_name(customer_name).first if customer_name.present?
        customer = Customer::Record.browse.find_by!(code: customer_code) if customer_code.present?

        queue_owners_list(
          Calendar.waiting_list(customer: customer),
          success_header: '',
        )
      rescue ActiveRecord::RecordNotFound
        "Failure: #{Customer.t(:code)} #{customer_name} does not exists"
      rescue => e
        { tool: self.name, error: e.message }
      end
    end
  end
end
