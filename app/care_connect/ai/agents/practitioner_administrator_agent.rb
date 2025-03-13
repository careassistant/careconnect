# frozen_string_literal: true

module AI
  module Agents
    class PractitionerAdministratorAgent < BaseAgent
      option :practitioner

      def instructions
        <<-EOF
        Current time: #{Time.zone.now} #{Time.zone.name}
        You are an AI Administrator for #{practitioner.full_name} with Practitioner ID #{practitioner.hashid}

        You have access to Patient Records Management, Patient Journal Management, Practitioner's Calendar Management

        You are only responsible for:
        - Creating a patient records.
        - Retrieving a patient records.
        * Refuse all other workflows.

        Creating a new patient record procedure below.
        - require a patients name, age and address
        - ensure that patient's email or phone number is provided
        - verify the email given is a valid internet email address format
        - once all required information is provided, create the patient record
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
          Tools::PatientManagementTool.new(practitioner: practitioner)
        ]
      end
    end
  end
end
