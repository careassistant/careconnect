# frozen_string_literal: true

module Customer
  class QueueTool < ApplicationTool
    option :conversation
    # INFO: Queue customer to any available pros
    # ------------------------------------------
    define_function :queue_to_any_pros,
      description: "Queue #{Customer.t(:term)} to any available #{Provider.t(:term)}" do
      property :customer_code,
        type: "string",
        description: "#{Customer.t(:code)}",
        required: true
    end

    def queue_to_any_pros(customer_code:)
      queue(
        customer_code: customer_code,
        to_owner: Organization.current
      )
    end

    def find_customer_event(customer)
      Organization.current.events.list(customer: customer).to_a.concat(
        available_profiles.filter_map { |profile| profile.events.list(customer: customer) }.flatten
      ).compact.first
    end

    def queue(customer_code:, to_owner:)
      customer = Record.browse.find_by!(code: customer_code)

      event = find_customer_event(customer)

      event ||= to_owner.events.queue.for(customer).queue_with_details(
        title: Customer.t(
          :appointment,
          name: customer.full_name
        )
      )

      event.owner = to_owner
      activity = event.new_record? ? :queue : :re_assigned
      if event.valid?(:queue) && event.save(context: :queue)
        event.create_activity(activity, owner: conversation.owner, recipient: to_owner)
        "Success: #{customer.full_name} queued \n#{event.to_string_json_queue}"
      else
        "Failure: Invalid queue: #{event.errors.full_messages.to_sentence}"
      end
    rescue ActiveRecord::RecordNotFound
      "Failure: #{Customer.t(:code)} #{customer_code} does not exists"
    end

    # INFO: Queue customer to a professional
    # --------------------------------------
    define_function :queue_to_pro, description: "Queue #{Customer.t(:term)} to a #{Provider.t(:term)}" do
      property :customer_code,
        type: "string",
        description: "#{Customer.t(:term)} #{Customer.t(:code)}",
        required: true
      property :profile_code,
        type: "string",
        description: "#{Provider.t(:term)} #{Provider.t(:code)}",
        required: true
    end

    def queue_to_pro(customer_code:, profile_code:)
      queue(
        customer_code: customer_code,
        to_owner: available_profiles.find_by!(code: profile_code)
      )
    rescue ActiveRecord::RecordNotFound
      "Failure: #{Provider.t(:term)} #{Provider.t(:code)} #{customer_code} does not exists"
    end

    # INFO: Customer queue waiting lists
    # ----------------------------------
    define_function :waiting_list, description: "Show queued #{Customer.t(:term)} for the day" do
      property :customer_code,
        type: "string",
        description: "Search Queued #{Customer.t(:term)} #{Customer.t(:code)}",
        required: false
      property :customer_name,
        type: "string",
        description: "Search Queued #{Customer.t(:term)} #{Customer.t(:full_name)}",
        required: false
    end

    def waiting_list(customer_name: nil, customer_code: nil)
      # INFO: sometimes tsvecor search by name returns empty, so list all customer instead
      customer = Record.browse.search_name(customer_name).first if customer_name.present?
      customer = Record.browse.find_by!(code: customer_code) if customer_code.present?

      queue_list(
        Organization.current.events.browse.list(customer: customer).status_upcoming.to_a.concat(
          available_profiles.filter_map do |profile|
            profile.events.list(customer: customer).status_upcoming
          end.flatten
        ).compact
      )
    rescue ActiveRecord::RecordNotFound
      "Failure: #{Customer.t(:code)} #{profile_code} does not exists"
    end

    def queue_list(events)
      return "Failure: Empty list" if events.blank?

      output = []

      events.group_by(&:owner).each do |owner, owner_events|
        output_owner = []
        owner_events.group_by(&:working_hour).each do |_working_hour, events|
          text = list_output(events)
          next if text.blank?

          output_owner << text
        end

        output << owner.name if owner
        output << output_owner
      end

      [
        "Success:",
        output.join("\n")
      ].join("\n")
    end

    def list_output(events)
      output = events.filter_map do |event|
        next if event.respond_to?(:neighbor_distance) && event.neighbor_distance > NEIGHBOR_DISTANCE_TOLERENACE

        event.to_string_json_queue
      end.join("\n")

      return if output.blank?

      output
    end

    # INFO: Customer in session lists
    # -------------------------------
    define_function :in_session_list, description: "Show In session #{Customer.t(:term)} for the day"

    def in_session_list
      queue_list(
        Organization.current.events.list.status_in_session.to_a.concat(
          available_profiles.filter_map do |profile|
            profile.events.list.status_in_session
          end.flatten
        ).compact
      )
    rescue ActiveRecord::RecordNotFound
      "Failure: #{Customer.t(:code)} #{profile_code} does not exists"
    end

    # INFO: Available (idle) providers
    # --------------------------------

    define_function :available_idle_pros, description: "Show available #{Provider.t(:term)} "
    def available_idle_pros
      output_profiles(available_profiles.currently_idle.browse)
    end

    define_function :all_pros, description: "Show all #{Provider.t(:term)} "
    def all_pros
      output_profiles(available_profiles.browse)
    end

    def output_profiles(profiles)
      return "Failure: no available #{Provider.t(:term)}" unless profiles.any?

      [
        "Success:",
        profiles.map(&:to_string_json_queue).join("\n")
      ].join("\n")
    end

    def available_profiles
      Provider::Profile.available_on(datetime: Time.zone.now).includes(:events)
    end

    # INFO: Customer serve
    # --------------------
    define_function :serve_customer, description: "Serve queued #{Customer.t(:term)}" do
      property :queue_id,
        type: "string",
        description: "#{Customer.t(:term)} #{Calendar.t(:queue_id)}",
        required: true

      property :profile_code,
        type: "string",
        description: "#{Provider.t(:term)} #{Provider.t(:code)}",
        required: true

      property :professional_service,
        type: "string",
        description: "#{Provider.t(:term)} #{Provider.t(:service)} description",
        required: true
    end

    def serve_customer(queue_id:, profile_code:, professional_service:)
      event = Calendar::Event.find(queue_id)

      profile = available_profiles.find_by!(code: profile_code)
      return "Failure: Currently in session #{profile.to_string_json_queue} " if profile.events.status_in_session.any?

      event.title     = professional_service
      event.owner     = profile
      event.status    = :in_session
      event.starts_at = Time.zone.now
      event.ends_at   = nil
      return "Failure: #{event.errors.full_messages.to_sentence}" unless event.valid?(:queue)

      event.save!(context: :queue)

      event.create_activity(:session_started, owner: conversation.owner, recipient: event.owner)

      in_session_list
    rescue ActiveRecord::RecordNotFound => e
      "Failure: #{e}"
    end

    # INFO: Customer done
    # -------------------
    define_function :end_session, description: "Settle/Conclude/Close in session #{Customer.t(:term)}" do
      property :queue_id,
        type: "string",
        description: "#{Customer.t(:term)} #{Calendar.t(:queue_id)}",
        required: true
    end

    def end_session(queue_id:)
      event = Calendar::Event.find(queue_id)

      event.duration = nil # INFO: recompute duration
      event.ends_at  = Time.zone.now
      event.status   = :occured

      return "Failure: #{event.errors.full_messages.to_sentence}" unless event.valid?(:queue)

      event.save!(context: :queue)

      event.create_activity(:session_ended, owner: conversation.owner, recipient: event.owner)

      [
        in_session_list,
        "Session ended: #{event.to_string_json_queue}"
      ].join("\n")
    rescue ActiveRecord::RecordNotFound => e
      "Failure: #{e}"
    end
  end
end
