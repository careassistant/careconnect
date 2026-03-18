# frozen_string_literal: true

module Calendar
  module ChatAgent::Tools
    class Base < Assistant::BaseTool

      def find_customer_event(customer)
        Organization.current.events
          .list(customer: customer).to_a
          .concat(available_profiles(customer: customer))
          .compact.first
      end

      def available_profiles(customer: nil)
        events = Provider::Profile.available_on(datetime: Time.zone.now.all_day).includes(:events)
        return events if customer.blank?
        events.filter_map { |profile| profile.events.list(customer: customer) }.flatten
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

          event.to_string_toon_queue
        end.join("\n")

        return if output.blank?

        output
      end
    end
  end
end
