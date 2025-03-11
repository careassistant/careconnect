# frozen_string_literal: true
module AI
  module Tools
    class ScheduleTool
      extend Langchain::ToolDefinition

      define_function :opening_hours, description: "Shows the opening hours" do
        property :practitioner_id, type: "string", description: "uuid identifier for the practitioner", required: true
      end

      define_function :verify_schedule, description: "Verify if date is available for booking" do
        property :future_date, type: "string", description: "string date time in ISO8601 format", required: true
        property :patient_id, type: "string", description: "record identifier for the patient", required: true
        property :practitioner_id, type: "string", description: "record identifier for the practitioner", required: true
      end

      define_function :book_schedule, description: "Book the scheduled date" do
        property :scheduled_date, type: "string", description: "string date time in ISO8601 format", required: true
        property :patient_id, type: "string", description: "record identifier for the patient", required: true
        property :practitioner_id, type: "string", description: "record identifier for the practitioner", required: true
      end

      def opening_hours(practitioner_id:)
        practitioner = Practitioner::Account.find(practitioner_id)
        [
          'Opening hours schedule',
          practitioner.schedules.open.map(&:to_s)
        ].flatten.join("\n")
      end

      def verify_schedule(future_date:, patient_id:, practitioner_id:)
        lookup_date = Time.zone.parse(future_date)
        practitioner = Practitioner::Account.find(practitioner_id)
        available = practitioner.working_hours.available?(lookup_date)
        blocked = practitioner.events.blocked?(lookup_date)

        if available && !blocked
          "Congratulations the date #{lookup_date} is available for booking."
        else
          "Unfortunately the #{lookup_date} is not available."
        end
      end

      def book_schedule(scheduled_date:, patient_id:, practitioner_id:)
        booked_date = Time.zone.parse(scheduled_date)
        practitioner = Practitioner::Account.find(practitioner_id)
        patient = Patient::Record.find patient_id

        event = practitioner.events.book(booked_date).for(patient)
        if event.save
          "Congratulations you've booked the date #{booked_date}"
        else
          "Unfortunately the #{booked_date} is not available."
        end
      end
    end
  end
end
