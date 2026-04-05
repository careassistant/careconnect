# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    class FinishSession < Base
      description "Finish a session for a in session #{Customer.t(:term)} with a #{Provider.t(:term)}. " \
                  "Moves the #{Customer.t(:term)} from in-session to finished/occurred status."

      param :queue_id, desc: "#{Calendar.t(:queue_id)} from the in-session list (NOT a #{Customer.t(:code)}). Get this by calling the in-session list tool first.", required: true

      def execute(queue_id:)
        event = Calendar::Event.find(queue_id)

        event.duration = nil # INFO: recompute duration
        event.ends_at  = Time.zone.now
        event.status   = :occured

        return "Failure: #{event.errors.full_messages.to_sentence}" unless event.valid?(:queue)

        event.save!(context: :queue)
        event.create_activity(:session_ended, owner: @chat.account, recipient: event.owner)
        broadcast_customers_today([event.customer.id])
        broadcast_providers_availability
        complete_order_from(booking: event)
        <<~SUCCESS
        Success: finished session #{event.customer.full_name}
        #{event.to_string_toon_queue}
        #{updated_in_session_list}
        #{updated_waiting_list}
        SUCCESS
      rescue ActiveRecord::RecordNotFound => e
        "Failure: #{e}"
      rescue => e
        { tool: self.name, error: e.message }
      end

      def complete_order_from(booking:)
        CheckoutOrderJob.perform_later(event_booking_id: booking.id)
      end
    end
  end
end
