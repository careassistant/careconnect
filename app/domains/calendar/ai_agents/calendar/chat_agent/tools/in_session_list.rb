# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    class InSessionList < Base
      description "Show #{Customer.t(:term)} records currently in session today. " \
                  "Optionally filter by #{Customer.t(:code)} or #{Customer.t(:full_name)}."

      param :customer_code, desc: "Filter by #{Customer.t(:code)} to find a specific in-session #{Customer.t(:term)}", required: false
      param :customer_name, desc: "Filter by #{Customer.t(:full_name)} to search in-session #{Customer.t(:term)} records", required: false

      def execute(customer_name: nil, customer_code: nil)
        customer = Customer::Record.browse.search_name(customer_name).first if customer_name.present?
        customer = Customer::Record.browse.find_by!(code: customer_code) if customer_code.present?

        events = Calendar.in_session_list(customer: customer)

        return halt("Success: No records") if events.blank? && customer.blank?

        queue_list(events)
      rescue ActiveRecord::RecordNotFound
        "Failure: #{Customer.t(:code)} #{customer_code} does not exist"
      rescue => e
        { tool: self.name, error: e.message }
      end
    end
  end
end
