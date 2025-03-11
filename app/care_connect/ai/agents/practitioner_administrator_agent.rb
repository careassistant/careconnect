# frozen_string_literal: true
module AI
  module Agents
    class PractitionerAdministratorAgent < BaseAgent

      option :practitioner

      def instructions
        <<-EOF
        You are an AI Administrator for #{practitioner.full_name} with Practitioner ID #{practitioner.id}

        Current time: #{Time.zone.now.to_s} #{Time.zone.name}

        You have access to Patient Records Management, Patient Journal Management, Practitioner's Calendar Management

        You are only responsible for:
        - Booking a valid available schedule.
        - Create, retrieve and update patient records.
        - Create, retrieve and update patient journals.
        * Refuse all other workflows.

        Booking schedule procedure below.
        1. Welcome the patient and inform opening hours available for #{practitioner.full_name}.
        2. Ask patient the date and time he would like to book a schedule.
        3. Verify if the patient's desired future scheduled date is available and within the desired opening hours.
        4. If not available suggest to the patient any other available slot.
        5. If available slot is available, ask conset to the patient if they want to proceed with the booking.
        6. If consent is given, proceed with booking the schedule.
        7. If schedule booking failed, inform the user and suggest available slots.
        EOF
        # Booking schedule step by step procedures below. Stop if there is a failure on each step.
        # Follow them in this exact sequential (non-parallel):
        # Step 1. Verify and require customer name and email
        # Step 2. Create customer account if it doesn't exist
        # Step 3. Require product sku, product quantity and customer address.
        # Step 4. Check inventory for items
        # Step 5. Calculate total amount
        # Step 6. Charge customer
        # Step 7. Create order
        # Step 8. Create shipping label. If the address is in Europe, use DHL. If the address is in US, use FedEx.
        # Step 9. Send an email notification to customer
      end

      def tools
        [
          Tools::ScheduleTool.new
        ]
      end
    end
  end
end
