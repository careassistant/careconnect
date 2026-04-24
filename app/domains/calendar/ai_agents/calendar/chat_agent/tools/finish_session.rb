# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    class FinishSession < Base
      description "Finish a session for a in session #{Customer.t(:term)} with a #{Provider.t(:term)}. " \
                  "Moves the #{Customer.t(:term)} from in-session to finished/occurred status."

      param :queue_id,
        desc: "#{Calendar.t(:queue_id)} from the in-session list (NOT a #{Customer.t(:code)}). " \
              "Get this by calling the in-session list tool first.",
        required: true

      def execute(queue_id:)
        event = Calendar::Event.find_by_hashid(queue_id)
        if event.blank?
          halt({
            status: :unfullfilled,
            message: "Failure: #{queue_id} not found"
          })
        end

        finish_event(event)

        unless event.valid?(:queue)
          return halt(
            {
              status: :unfullfilled,
              message: "Failure: #{event.errors.full_messages.to_sentence}"
            }.to_json
          )
        end

        persist_finish(event)
      rescue ActiveRecord::RecordNotFound => e
        halt({status: :unfullfilled, message: "Failure: #{e}"}.to_json)
      rescue => e
        halt({status: :unfullfilled, message: "Error: #{e.message}"}.to_json)
      end

      def complete_order_from(booking:)
        CheckoutOrderJob.perform_later(event_booking_id: booking.id)
      end

      private

      def finish_event(event)
        event.duration = nil # INFO: recompute duration
        event.ends_at  = Time.zone.now
        event.status   = :occured
      end

      def persist_finish(event)
        event.save!(context: :queue)
        event.create_activity(:session_ended, owner: @chat.account, recipient: event.owner)
        broadcast_customers_today([event.customer.id])
        broadcast_providers_availability
        complete_order_from(booking: event)

        halt(
          {
            status: :done,
            message: "Session finished: #{event.customer.full_name}",
            # data: {
            #   type: "queue",
            #   toon: "#{event.to_string_toon_queue}\n---\n#{updated_in_session_list}\n---\n#{updated_waiting_list}"
            # }
          }.to_json
        )
      end
    end
  end
end
