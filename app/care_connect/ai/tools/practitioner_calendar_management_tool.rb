# frozen_string_literal: true

module AI
  module Tools
    class PractitionerCalendarManagementTool < BaseTool
      extend Langchain::ToolDefinition

      include ActionView::Helpers::TranslationHelper

      option :practitioner

      RESULT_LIMIT                 = 20
      NEIGHBOR_DISTANCE_TOLERENACE = 0.20

      define_function :create_event, description: "Creates a new calendar event for a practitioner" do
        property :event_title,
          type: "string",
          description: "Title of the event",
          required: false
        property :patient_code,
          type: "string",
          description: "Patient's #{Patient::Record.human_attribute_name(:code)}",
          required: false
        property :event_description,
          type: "string",
          description: "Description of the event",
          required: false
        property :event_date,
          type: "string",
          description: "Date of the event in ISO8601 format",
          required: true
        property :event_time,
          type: "string",
          description: "Time of the event in HH:MM 24-hour format",
          required: true
        property :event_duration,
          type: "number",
          description: "duration in minutes, default is 3600",
          required: false
        property :force,
          type: "boolean",
          description: "forcefully create the event, default false",
          required: false
      end

      define_function :query_events,
        description: "Query calendar events for a practitioner, result limit is #{RESULT_LIMIT}" do
        property :date,
          type: "string",
          description: "Date to filter events in ISO8601 format, blank value show all upcoming events",
          required: false
        property :query,
          type: "string",
          description: "Search string for event title, description, organizer and participants",
          required: false
      end

      def create_event(
        event_date:, event_time:, event_duration: 1.hour.to_i,
        patient_code: nil, event_title: nil, event_description: nil, force: false
      )
        schedule_date = Time.parse(event_time, Date.parse(event_date))
        patient       = Patient::Record.browse.find_by!(code: patient_code) if patient_code.present?

        event = practitioner.events
          .book(schedule_date, duration: event_duration).for(patient)
          .with_details(title: event_title, description: event_description)

        context = force ? :create_overlapping_event : :create

        if event.valid?(context) && event.save(context: context)
          "Event created for practitioner #{practitioner.full_name}\n#{event.to_string_event}"
        else
          suffix_messages = t(:suggest_force_create_event) if event.errors.group_by_attribute[:starts_at].map(&:type).include?(:blocked)
          "Invalid event: #{event.errors.full_messages.to_sentence}\n#{suffix_messages}"
        end
      rescue ActiveRecord::RecordNotFound
        "Patient's #{Patient::Record.human_attribute_name(:code)} #{patient_code} does not exists"
      end

      def query_events(date: Time.zone.now.iso8601, query: nil)
        events = practitioner.events.on(Time.zone.parse(date))
        events = if query.present?
                   events.search_vector(query).ascending_event
                 else
                   events.ascending_event
                 end
        events_output(events, query)
      end

      def events_output(events, _query)
        return "No events found" if events.blank?

        output = events.filter_map do |event|
          next if event.respond_to?(:neighbor_distance) && event.neighbor_distance > NEIGHBOR_DISTANCE_TOLERENACE

          event.to_string_event
        end.join("\n\n")

        return "No events found" if output.blank?

        [
          "Calendar event's found:",
          output
        ].join("\n")
      end
    end
  end
end
