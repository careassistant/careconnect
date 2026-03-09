# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    class StartSession < Base
      description "Start a session for a queued #{Customer.t(:term)} with a #{Provider.t(:term)}. " \
                  "Moves the #{Customer.t(:term)} from waiting to in-session status."

      param :queue_id, desc: "#{Calendar.t(:queue_id)} of the queued #{Customer.t(:term)} event from the waiting list", required: true
      param :pro_code, desc: "#{Provider.t(:code)} of the #{Provider.t(:term)} who will handle the session", required: true
      param :professional_service, desc: "Description of the #{Provider.t(:service)} being provided during the session", required: true

      def execute(queue_id:, pro_code:, professional_service:)
        event = Calendar::Event.find(queue_id)

        profile = available_profiles.find_by!(code: pro_code)
        return "Failure: Currently in session #{profile.to_string_toon_queue} " if profile.events.status_in_session.any?

        event.title     = professional_service
        event.owner     = profile
        event.status    = :in_session
        event.starts_at = Time.zone.now
        event.ends_at   = nil
        return "Failure: #{event.errors.full_messages.to_sentence}" unless event.valid?(:queue)

        event.save!(context: :queue)
        event.create_activity(:session_started, owner: @chat.account, recipient: event.owner)
        "Session started: #{event.customer.full_name} in session \n#{event.to_string_toon_queue}"
      rescue ActiveRecord::RecordNotFound => e
        "Failure: #{e}"
      rescue => e
        { tool: self.name, error: e.message }
      end
    end
  end
end
