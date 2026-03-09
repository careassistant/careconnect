# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    class FinishSession < Base
      description "Finish a session for a in session #{Customer.t(:term)} with a #{Provider.t(:term)}. " \
                  "Moves the #{Customer.t(:term)} from in-session to finished/occurred status."

      param :queue_id, desc: "#{Calendar.t(:queue_id)} of the in session #{Customer.t(:term)} event", required: true

      def execute(queue_id:)
        event = Calendar::Event.find(queue_id)

        event.duration = nil # INFO: recompute duration
        event.ends_at  = Time.zone.now
        event.status   = :occured

        return "Failure: #{event.errors.full_messages.to_sentence}" unless event.valid?(:queue)

        event.save!(context: :queue)
        event.create_activity(:session_ended, owner: @chat.account, recipient: event.owner)
        "Session ended: #{event.customer.full_name} in session \n#{event.to_string_toon_queue}"
      rescue ActiveRecord::RecordNotFound => e
        "Failure: #{e}"
      rescue => e
        { tool: self.name, error: e.message }
      end
    end
  end
end
