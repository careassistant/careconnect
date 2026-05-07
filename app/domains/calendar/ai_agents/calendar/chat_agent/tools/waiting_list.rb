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

        events = Calendar.waiting_list(customer: customer)

        # Halt when the list is empty and no filter was given — this is a "show all" view
        # call (not a lookup for start_session). halt() stops the ruby_llm tool loop so
        # Mistral-small cannot re-enter this tool in the same turn.
        return halt("Success: No records") if events.blank? && customer.blank?

        queue_owners_list(events, success_header: '')
      rescue ActiveRecord::RecordNotFound
        "Failure: #{Customer.t(:code)} #{customer_code} does not exist"
      rescue => e
        { tool: self.name, error: e.message }
      end
    end
  end
end
