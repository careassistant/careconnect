# frozen_string_literal: true

module Practitioner
  class CalendarManagementTool < ApplicationTool
    extend Langchain::ToolDefinition

    include ActionView::Helpers::TranslationHelper

    option :practitioner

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

    def create_event(
      event_date:, event_time:, event_duration: 1.hour.to_i,
      patient_code: nil, event_title: nil, event_description: nil, force: false
    )
      schedule_date = Time.zone.parse([event_date, event_time].join(" "))
      patient       = Patient::Record.browse.find_by!(code: patient_code) if patient_code.present?

      event = practitioner.events
        .book(schedule_date, duration: event_duration).for(patient)
        .with_details(title: event_title, description: event_description)

      context = force ? :create_overlapping_event : :create

      if event.valid?(context) && event.save(context: context)
        "Success: Event created for practitioner #{practitioner.full_name}\n#{event.to_string_json_event}"
      else
        suffix_messages = t(:suggest_force_create_event) if event.errors.group_by_attribute[:starts_at]&.map(&:type)&.include?(:blocked)
        "Failure: Invalid event: #{event.errors.full_messages.to_sentence}\n#{suffix_messages}"
      end
    rescue ActiveRecord::RecordNotFound
      "Failure: Patient's #{Patient::Record.human_attribute_name(:code)} #{patient_code} does not exists"
    end

    define_function :queue_patient, description: "Queue patient to current time slot available" do
      property :patient_code,
        type: "string",
        description: "Patient's #{Patient::Record.human_attribute_name(:code)}",
        required: true
    end

    def queue_patient(patient_code:)
      patient = Patient::Record.browse.find_by!(code: patient_code)

      event = practitioner.events
        .queue.for(patient).with_details(title: patient.full_name)

      if event.valid?(:queue) && event.save
        "Success: Event created for practitioner #{practitioner.full_name}\n#{event.to_string_json_event}"
      else
        "Failure: Invalid event: #{event.errors.full_messages.to_sentence}"
      end
    rescue ActiveRecord::RecordNotFound
      "Failure: Patient's #{Patient::Record.human_attribute_name(:code)} #{patient_code} does not exists"
    end

    define_function :update_event, description: "Update calendar event or appointment" do
      property :event_id,
        type: "string",
        description: "Event id to update",
        required: true
      property :event_title,
        type: "string",
        description: "Title of the event",
        required: false
      property :event_description,
        type: "string",
        description: "Description of the event",
        required: false
      property :start_date_time,
        type: "string",
        description: "Starting date time to filter events in ISO8601 format, blank value show all upcoming events",
        required: false
      property :end_date_time,
        type: "string",
        description: "Ending date time to filter events in ISO8601 format, default value is end of day of starting date",
        required: false
    end

    def update_event(event_id:, event_description: nil, event_title: nil, start_date_time: nil, end_date_time: nil)
      event = practitioner.events.find(event_id)

      event.title       = event_title if event_title.present?
      event.description = event_description if event_description.present?
      event.starts_at   = start_date_time if start_date_time.present?
      event.ends_at     = end_date_time if end_date_time.present?

      if event.valid?(:create_overlapping_event) && event.save(context: :create_overlapping_event)
        "Success: Event updated\n#{event.to_string_json_event}"
      else
        "Failure: id event\n#{event.errors.full_messages.to_sentence}"
      end
    end

    define_function :query_events,
      description: "Query calendar events or appointments for a practitioner, result limit is #{RESULT_LIMIT}" do
      property :start_date_time,
        type: "string",
        description: "Starting date time to filter events in ISO8601 format, blank value show all upcoming events",
        required: false
      property :end_date_time,
        type: "string",
        description: "Ending date time to filter events in ISO8601 format, default value is end of day of starting date",
        required: false
      property :query,
        type: "string",
        description: "String to filter for event title, description, organizer and participants",
        required: false
    end

    def query_events(start_date_time: Time.zone.now.iso8601, end_date_time: Time.zone.now.end_of_day.iso8601,
                     query: nil)
      # events = practitioner.events.on(Time.zone.parse(start_date_time))
      date_time_range = Time.zone.parse(start_date_time)..Time.zone.parse(end_date_time)

      events = practitioner.events.between(date_time_range)
      events = if query.present?
                 events.search_vector(query, limit: RESULT_LIMIT).ascending_event
               else
                 events.ascending_event
               end
      events_output(events, query)
    end

    private

    def events_output(events, _query)
      return "Failure: No events found" if events.blank?

      output = events.filter_map do |event|
        next if event.respond_to?(:neighbor_distance) && event.neighbor_distance > NEIGHBOR_DISTANCE_TOLERENACE

        event.to_string_json_event
      end.join("\n\n")

      return "Failure: No events found" if output.blank?

      [
        "Success:",
        "Calendar event's found:",
        output
      ].join("\n")
    end
  end
end
