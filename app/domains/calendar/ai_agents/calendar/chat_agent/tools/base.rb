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

      def queue_list(events, success_header: 'Success:', blank_failure: "Failure: Empty list")
        return blank_failure if events.blank?

        [
          success_header,
          list_output(events).to_toon
        ].join("\n")
      end

      def queue_owners_list(events, success_header: 'Success:', blank_failure: "Failure: Empty list")
        return blank_failure if events.blank?

        output = Hash.new { |h, k| h[k] = [] }

        events.group_by(&:owner).each do |owner, owner_events|
          output_owner = []
          owner_events.group_by(&:working_hour).each do |_working_hour, events|
            line = list_output(events)
            next if line.blank?

            output_owner << line
          end

          # output << output_owner
          output[owner.name] << output_owner
        end

        [
          success_header,
          output.to_toon
        ].join("\n")

      end

      def list_output(events)
        output = events.filter_map do |event|
          next if event.respond_to?(:neighbor_distance) && event.neighbor_distance > NEIGHBOR_DISTANCE_TOLERENACE

          event.to_string_hash_queue
        end

        return if output.blank?

        output
      end

      def updated_waiting_list
        queue_list(
          Organization.current.events.browse.list.status_upcoming.to_a.concat(
            available_profiles.filter_map do |profile|
              profile.events.list.status_upcoming
            end.flatten
          ).compact,
          success_header: 'Updated Waiting List',
          blank_failure: ''
        )
      end

      def updated_in_session_list
        queue_list(
          Organization.current.events.browse.list
            .status_in_session.to_a.concat(
              available_profiles.filter_map do |profile|
                profile.events.list.status_in_session
              end.flatten
            ).compact,
          success_header: 'Updated In Session List',
          blank_failure: ''
        )
      end

      def broadcast_customers_today(customer_ids = [])
        Assistant::SendCustomersTodayJob.perform_later(customer_ids)
      end

      def broadcast_providers_availability
        Assistant::SendAvailableProvidersJob.perform_later
      end
    end
  end
end
