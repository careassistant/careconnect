# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    class Queue < Base
      description "Queue a #{Customer.t(:term)} to a specific #{Provider.t(:term)} or to any available #{Provider.t(:term)}. " \
                  "If no #{Provider.t(:code)} is provided, assigns to any available #{Provider.t(:term)}."

      param :customer_code, desc: "#{Customer.t(:code)} of the #{Customer.t(:term)} to queue", required: true
      param :pro_code, desc: "#{Provider.t(:code)} of the target #{Provider.t(:term)} (omit to assign to any available)", required: false

      def execute(customer_code:, pro_code: nil)
        customer = Customer::Record.browse.find_by!(code: customer_code)
        to_owner = Provider::Profile.find_by(code: pro_code) || Organization.current

        event = find_customer_event(customer)

        event ||= to_owner.events.queue.for(customer)
          .queue_with_details(
            title: Customer.t(:appointment, name: customer.full_name)
          )

        event.owner = to_owner
        activity = event.new_record? ? :queue : :re_assigned

        if event.valid?(:queue) && event.save(context: :queue)
          event.create_activity(activity, owner: @chat.account, recipient: to_owner)
          broadcast_customers_today(customer)
          <<~SUCCESS
          Success:
          #{customer.full_name} queued
          #{event.to_string_toon_queue}
          #{updated_waiting_list}
          SUCCESS
        else
          "Failure: Invalid queue: #{event.errors.full_messages.to_sentence}"
        end
      rescue ActiveRecord::RecordNotFound
        "Failure: #{Customer.t(:code)} #{customer_code} does not exists"
      rescue => e
        { tool: self.name, error: e.message }
      end

      def broadcast_customers_today(customer)
        Assistant::SendCustomersTodayJob.perform_later([customer.id])
      end
    end
  end
end
