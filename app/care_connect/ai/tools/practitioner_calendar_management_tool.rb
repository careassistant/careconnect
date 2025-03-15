# frozen_string_literal: true

module AI
  module Tools
    class PractitionerCalendarManagementTool < BaseTool
      extend Langchain::ToolDefinition

      option :practitioner

      RESULT_LIMIT = 20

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
      end

      define_function :query_events, description: "Query calendar events for a practitioner, result limit is #{RESULT_LIMIT}" do
        property :date,
          type: "string",
          description: "Date to filter events in ISO8601 format, if blank, it will show all upcoming events",
          required: false
      end

      def create_event(
        event_date:, event_time:, event_duration: 1.hour.to_i,
        patient_code: nil, event_title: nil, event_description: nil
      )
        schedule_date = Time.parse(event_time, Date.parse(event_date))
        patient       = Patient::Record.browse.find_by!(code: patient_code) if patient_code.present?

        event = practitioner.events
          .book(schedule_date, duration: event_duration).for(patient)
          .with_details(title: event_title, description: event_description)

        if event.valid? && event.save
          "Event created for practitioner #{practitioner.full_name}\n#{event.to_string_event}"
        else
          "Invalid event: #{event.errors.full_messages.to_sentence}"
        end
      rescue ActiveRecord::RecordNotFound
        "Patient's #{Patient::Record.human_attribute_name(:code)} #{patient_code} does not exists"
      end

      def query_events(date: nil)

      end
    end
  end
end
