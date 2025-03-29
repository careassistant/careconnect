# frozen_string_literal: true

module Customer
  class QueueTool < ApplicationTool
    # INFO: Queue customer
    # -------------------
    define_function :queue, description: "Queue #{Customer.t(:term)} to current time slot available" do
      property :customer_code,
        type: "string",
        description: "#{Customer.t(:code)}",
        required: true
      property :profile_code,
        type: "string",
        description: "#{Provider.t(:code)}",
        required: false
    end

    def queue(customer_code:, profile_code: nil)
      customer = Record.browse.find_by!(code: customer_code)

      events_queue = profile_code.blank? ? Organization.current.events.queue : Provider::Profile.find_by!(code: profile_code).events.queue

      event = events_queue.for(customer).queue_with_details(title: Customer.t(:appointment, name: customer.full_name))

      if event.valid?(:queue) && event.save(context: :queue)
        "Success: #{customer.full_name} queued \n#{event.to_string_json_queue}"
      else
        "Failure: Invalid queue: #{event.errors.full_messages.to_sentence}"
      end
    rescue ActiveRecord::RecordNotFound
      "Failure: #{Customer.t(:code)} #{customer_code} does not exists"
    end

    # INFO: Customer queue lists
    # --------------------------
    define_function :list, description: "Show all of queued #{Customer.t(:term)} for the day" do
      property :customer_code,
        type: "string",
        description: "#{Customer.t(:code)}",
        required: false
    end

    def list(customer_code: nil)
      customer = Record.browse.find_by!(code: customer_code) if customer_code.present?

      list = if customer_code.present?
               Calendar::Event.where(customer: customer).list
             else
               Organization.current.events.list.to_a.concat(
                 available_profiles.filter_map { |profile| profile.events.list }.flatten
               ).compact
             end

      return "Failure: Empty list" if list.blank?

      output = []

      list.group_by(&:owner).each do |owner, owner_events|
        output_owner = []
        owner_events.group_by(&:working_hour).each do |working_hour, events|
          text = list_output(events)
          next if text.blank?

          output_owner << working_hour.hours(format: "%-l%P").flatten.flatten.join(" - ")
          output_owner << text
        end

        output << owner.name if owner
        output << output_owner
      end

      [
        "Success:",
        output.join("\n")
      ].join("\n")
    rescue ActiveRecord::RecordNotFound
      "Failure: #{Customer.t(:code)} #{profile_code} does not exists"
    end

    def list_output(events)
      output = events.filter_map do |event|
        next if event.respond_to?(:neighbor_distance) && event.neighbor_distance > NEIGHBOR_DISTANCE_TOLERENACE

        event.to_string_json_queue
      end.join("\n")

      return if output.blank?

      output
    end

    # INFO: Available providers
    # --------------------------

    define_function :available_idle_pros, description: "Show available idle #{Provider.t(:term)} "
    def available_idle_pros
      pros = available_profiles.currently_idle.browse
      return "Failure: no available #{Provider.t(:term)}" unless pros.any?

      [
        "Success:",
        pros.map(&:to_string_json_queue).join("\n")
      ].join("\n")
    end

    def available_profiles
      Provider::Profile.available_on(datetime: Time.zone.now).includes(:events)
    end

    # INFO: Customer serve
    # --------------------------
    define_function :serve_customer, description: "Serve queued #{Customer.t(:term)}" do
      property :queue_id,
        type: "string",
        description: "#{Customer.t(:term)} #{Calendar.t(:queue_id)}",
        required: true

      property :profile_code,
        type: "string",
        description: "#{Provider.t(:term)} #{Provider.t(:code)}",
        required: true
    end

    def serve_customer(queue_id:, profile_code:)
      event = Calendar::Event.find(queue_id)

      event.owner     = available_profiles.find_by!(code: profile_code)
      event.status    = :in_session
      event.starts_at = Time.zone.now
      event.ends_at   = nil

      return "Failure: #{event.errors.full_messages.to_sentence}" unless event.valid?(:queue)

      event.save!(context: :queue)

      list
    rescue ActiveRecord::RecordNotFound => e
      "Failure: #{e}"
    end

    # INFO: Customer done
    # --------------------------
    define_function :settle, description: "Settle/Conclude/Close in session #{Customer.t(:term)}" do
      property :queue_id,
        type: "string",
        description: "#{Customer.t(:term)} #{Calendar.t(:queue_id)}",
        required: true
    end

    def settle(queue_id:)
      event = Calendar::Event.find(queue_id)

      event.duration = nil
      event.status = :occured

      return "Failure: #{event.errors.full_messages.to_sentence}" unless event.valid?(:queue)

      event.save!(context: :queue)

      list
    rescue ActiveRecord::RecordNotFound => e
      "Failure: #{e}"
    end
  end
end
