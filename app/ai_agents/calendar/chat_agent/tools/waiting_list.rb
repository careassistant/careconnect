# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    class WaitingList < Base
      description "Show today's waiting list of queued #{Customer.t(:term)} records. " \
                  "Optionally filter by #{Customer.t(:code)} or #{Customer.t(:full_name)}."

      param :customer_code, desc: "Filter by #{Customer.t(:code)} to find a specific queued #{Customer.t(:term)}", required: false
      param :customer_name, desc: "Filter by #{Customer.t(:full_name)} to search queued #{Customer.t(:term)} records", required: false

      def execute(customer_name: nil, customer_code: nil)
        # INFO: sometimes tsvecor search by name returns empty, so list all customer instead
        customer = Customer::Record.browse.search_name(customer_name).first if customer_name.present?
        customer = Customer::Record.browse.find_by!(code: customer_code) if customer_code.present?

        queue_list(
          Organization.current.events.browse.list(customer: customer).status_upcoming.to_a.concat(
            available_profiles.filter_map do |profile|
              profile.events.list(customer: customer).status_upcoming
            end.flatten
          ).compact
        )
      rescue ActiveRecord::RecordNotFound
        "Failure: #{Customer.t(:code)} #{profile_code} does not exists"
      rescue => e
        { tool: self.name, error: e.message }
      end
    end
  end
end
