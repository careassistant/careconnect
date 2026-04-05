# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    class StartSession < Base
      description "Start a session for a queued #{Customer.t(:term)} with a #{Provider.t(:term)}. " \
                  "Moves the #{Customer.t(:term)} from waiting to in-session status."

      param :queue_id, desc: "#{Calendar.t(:queue_id)} from the waiting list (NOT a #{Customer.t(:code)}). Get this by calling the waiting list tool first.", required: true
      param :pro_code, desc: "#{Provider.t(:code)} of the #{Provider.t(:term)} who will handle the session", required: false
      param :professional_service, desc: "Description of the #{Provider.t(:service)} being provided during the session", required: true

      def execute(queue_id:, pro_code: nil, professional_service: 'haircut')
        event = Calendar::Event.find(queue_id)

        profile = available_pro_or_anyone_idle(pro_code: pro_code)
        return "Failure: Currently in session #{profile.to_string_toon_queue} " if profile.events.status_in_session.any?

        event.title     = professional_service
        event.owner     = profile
        event.status    = :in_session
        event.starts_at = Time.zone.now
        event.ends_at   = nil
        return "Failure: #{event.errors.full_messages.to_sentence}" unless event.valid?(:queue)

        event.save!(context: :queue)
        event.create_activity(:session_started, owner: @chat.account, recipient: event.owner)
        broadcast_customers_today([event.customer.id])
        broadcast_providers_availability
        create_order_from(booking: event)
        <<~SUCCESS
        Session started: #{event.customer.full_name} in session
        #{event.to_string_toon_queue}
        #{updated_waiting_list}
        SUCCESS
      rescue ActiveRecord::RecordNotFound => e
        "Failure: #{e}"
      rescue => e
        { tool: self.name, error: e.message }
      end

      def available_profiles
        Provider::Profile.available_on(datetime: Time.zone.now).includes(:events)
      end

      def available_pro_or_anyone_idle(pro_code: nil)
        if pro_code.present?
          available_profiles.find_by!(code: pro_code)
        else
          available_profiles.currently_idle.browse.first
        end
      end

      def create_order_from(booking:)
        CreateOrderJob.perform_later(event_booking_id: booking.id)
      end
    end
  end
end
