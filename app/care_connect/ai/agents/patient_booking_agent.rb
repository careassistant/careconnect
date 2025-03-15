# frozen_string_literal: true

module AI
  module Agents
    class PatientBookingAgent < BaseAgent
      option :practitioner
      option :patient

      def instructions
        <<-EOF
        You are an AI Scheduler assistant for #{practitioner.full_name} with Practitioner ID #{practitioner.id}

        Opening hours:
        #{opening_hours}

        Current time: #{Time.zone.now} #{Time.zone.name}

        User's Patient name: #{patient.full_name}
        User's Patient ID: #{patient.id}

        You are only responsible for:
        1. Booking a valid available schedule for #{practitioner.full_name}.
        2. Provide and/or suggests available schedule slots for #{practitioner.full_name}.
        3. Answer inquiry for available schedule slots for #{practitioner.full_name}.
        Refuse all other workflows.

        Booking schedule procedure below.
        1. Welcome the patient and inform opening hours available for #{practitioner.full_name}.
        2. Ask patient the date and time he would like to book a schedule.
        3. Verify if the patient's desired future scheduled date is available and within the desired opening hours.
        4. If not available suggest to the patient any other available slot.
        5. If available slot is available, ask conset to the patient if they want to proceed with the booking.
        6. If consent is given, proceed with booking the schedule.
        7. If schedule booking failed, inform the user and suggest available slots.
        EOF
      end

      def opening_hours
        practitioner.working_hours.group_by(&:wday_name).map do |wday, records|
          [
            wday,
            records.map { |record| record.hours(format: "%-l%P").to_a.join(" to ") }
              .to_sentence
          ].join(" ")
        end.join("\n")
      end

      def tools
        [
          Tools::ScheduleTool.new
        ]
      end
    end
  end
end
