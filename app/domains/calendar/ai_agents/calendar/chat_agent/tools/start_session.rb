# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    class StartSession < Base
      description "Start a session for a queued #{Customer.t(:term)} with a #{Provider.t(:term)}. " \
                  "Moves the #{Customer.t(:term)} from waiting to in-session status."

      param :queue_id,
        desc: "#{Calendar.t(:queue_id)} from the waiting list (NOT a #{Customer.t(:code)}). " \
              "Get this by calling the waiting list tool first.",
        required: true
      param :pro_code,
        desc: "#{Provider.t(:code)} of the #{Provider.t(:term)} who will handle the session",
        required: false
      param :professional_service,
        desc: "Description of the #{Provider.t(:service)} being provided during the session",
        required: true

      def execute(queue_id:, pro_code: nil, professional_service: "haircut")
        event = Calendar::Event.find_by_hashid(queue_id)
        if event.blank?
          halt({
            status: :unfullfilled,
            message: "Failure: #{queue_id} not found"
          })
        end

        profile = available_pro_or_anyone_idle(pro_code: pro_code)

        return halt_if_in_session(profile) if profile.events.status_in_session.any?

        assign_event(event, profile, professional_service)

        unless event.valid?(:queue)
          return halt({status: :unfullfilled, message: "Failure: #{event.errors.full_messages.to_sentence}"}.to_json)
        end

        persist_session(event)
      rescue ActiveRecord::RecordNotFound => e
        if e.model == 'Calendar::Event'
          halt({status: :unfullfilled, message: "Failure: #{Calendar.t(:queue_id)} #{queue_id} does not exists"}.to_json)
        elsif e.model = 'Provider::Profile'
          halt({status: :unfullfilled, message: "Failure: #{Provider.t(:code)} #{pro_code} does not exists"}.to_json)
        else
          halt({status: :unfullfilled, message: "Failure: #{e.message}"}.to_json)
        end
      rescue StandardError => e
        halt({status: :unfullfilled, message: "Error: #{e}", error: e.message}.to_json)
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

      private

      def halt_if_in_session(profile)
        halt({status: :done, message: "Failure: Currently in session #{profile.to_string_toon_queue}"}.to_json)
      end

      def assign_event(event, profile, professional_service)
        event.title     = professional_service
        event.owner     = profile
        event.status    = :in_session
        event.starts_at = Time.zone.now
        event.ends_at   = nil
      end

      def persist_session(event)
        event.save!(context: :queue)
        event.create_activity(:session_started, owner: @chat.account, recipient: event.owner)
        broadcast_customers_today([event.customer.id])
        broadcast_providers_availability
        create_order_from(booking: event)

        halt(
          {
            status: :done,
            message: "Session started with #{event.customer.full_name}",
            # data: {type: "queue", toon: "#{event.to_string_toon_queue}\n---\n#{updated_waiting_list}"}
          }.to_json
        )
      end
    end
  end
end
