# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    class Queue < Base
      description "Queue a #{Customer.t(:term)} to a specific #{Provider.t(:term)} or to any available " \
                  "#{Provider.t(:term)}. If no #{Provider.t(:code)} is provided, assigns to any available " \
                  "#{Provider.t(:term)}."

      param :customer_code, desc: "#{Customer.t(:code)} of the #{Customer.t(:term)} to queue", required: true
      param :pro_code,
        desc: "#{Provider.t(:code)} of the target #{Provider.t(:term)} (omit to assign to any available)",
        required: false

      def execute(customer_code:, pro_code: nil)
        customer = Customer::Record.browse.find_by!(code: customer_code)
        to_owner = Provider::Profile.find_by(code: pro_code) || Organization.current
        event    = find_or_build_event(customer, to_owner)

        event.owner = to_owner
        activity    = event.new_record? ? :queue : :re_assigned

        if event.valid?(:queue) && event.save(context: :queue)
          on_queue_success(event, customer, to_owner, activity)
        else
          halt({status: :unfullfilled, message: "Failure: Invalid queue: #{event.errors.full_messages.to_sentence}"}.to_json)
        end
      rescue ActiveRecord::RecordNotFound => e
        if e.model == 'Customer::Record'
          ({status: :unfullfilled, message: "Failure: #{Customer.t(:code)} #{customer_code} does not exists"}.to_json)
        elsif e.model = 'Provider::Profile'
          halt({status: :unfullfilled, message: "Failure: #{Provider.t(:code)} #{pro_code} does not exists"}.to_json)
        else
          halt({status: :unfullfilled, message: "Failure: #{e.message}"}.to_json)
        end
      rescue => e
        halt({status: :unfullfilled, message: "Error: #{e.message}"}.to_json)
      end

      private

      def find_or_build_event(customer, to_owner)
        find_customer_event(customer) ||
          to_owner.events.queue.for(customer)
            .queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
      end

      def on_queue_success(event, customer, to_owner, activity)
        event.create_activity(activity, owner: @chat.account, recipient: to_owner)
        broadcast_customers_today([customer.id])
        (
          {
            status: :done,
            message: "Success: #{customer.full_name} queued",
            # data: {type: "queue", toon: "#{event.to_string_toon_queue}\n---\n#{updated_waiting_list}"}
          }.to_json
        )
      end
    end
  end
end
