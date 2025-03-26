# frozen_string_literal: true

module Practitioner
  class QueueManagementTool < ApplicationTool
    extend Langchain::ToolDefinition

    include ActionView::Helpers::TranslationHelper

    option :practitioner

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

      if event.valid?(:queue) && event.save(context: :queue)
        "Success: #{patient.full_name} queued \n#{event.to_string_json_queue}"
      else
        "Failure: Invalid queue: #{event.errors.full_messages.to_sentence}"
      end
    rescue ActiveRecord::RecordNotFound
      "Failure: Patient's #{Patient::Record.human_attribute_name(:code)} #{patient_code} does not exists"
    end

    define_function :list_patients, description: "Show all of queued patients for the day" do
      property :patient_code,
        type: "string",
        description: "Patient's #{Patient::Record.human_attribute_name(:code)}",
        required: false
    end

    def list_patients(patient_code: nil)
      patient = Patient::Record.browse.find_by!(code: patient_code) if patient_code.present?

      list = practitioner.events.list
      list = list.where(customer: patient) if patient_code.present?
      return "Failure: Empty list" if list.blank?

      output = []

      list.group_by(&:working_hour).each do |working_hour, events|
        text = list_output(events)
        next if text.blank?

        output << working_hour.hours(format: "%-l%P").flatten.flatten.join(" - ")
        output << text
      end

      [
        "Success:",
        output.join("\n")
      ].join("\n")
    rescue ActiveRecord::RecordNotFound
      "Failure: Patient's #{Patient::Record.human_attribute_name(:code)} #{patient_code} does not exists"
    end

    define_function :serve_patient, description: "Serve queued patient"

    def serve_patient
      list = practitioner.events.list
      return "Failure: Empty list" if list.blank?

      patient = list.in_order_of(:status, [:in_session, :upcoming]).first
      if patient.status_upcoming?
        patient.status_in_session!
      else
        next_patient = patient.lower_item
        patient.status_occured!
        next_patient.status_in_session! if next_patient.present?
      end

      list_patients
    end

    define_function :skip_patient, description: "Skip queued patient"

    def skip_patient
      list = practitioner.events.list
      return "Failure: Empty list" if list.blank?

      patient = list.in_order_of(:status, [:in_session, :upcoming]).first
      patient.status_cancelled!

      list_patients
    end

    private

    def list_output(events)
      output = events.filter_map do |event|
        next if event.respond_to?(:neighbor_distance) && event.neighbor_distance > NEIGHBOR_DISTANCE_TOLERENACE

        event.to_string_json_queue
      end.join("\n")

      return if output.blank?

      output
    end
  end
end
