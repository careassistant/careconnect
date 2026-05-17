# frozen_string_literal: true

module Assistant
  module AI
    module FieldExtractor
      class SessionSchema < RubyLLM::Schema
        SYSTEM_PROMPT = <<~PROMPT
          You extract structured fields from a service-industry booking request
          (salon, barbershop, spa). The user message is a free-text command from
          staff to book a session for a customer.

          Identify and extract:
            - customer_name: who is being served
            - service_names: ALL services or treatments mentioned (haircut, massage,
              manicure, hair color, etc.). Even one service must be returned as an
              array element.
            - provider_name: the staff member who will perform the service
            - customer_code: a code like C-ABC if explicitly written in the message

          Only include fields that are present in the message. Do not invent data.
        PROMPT

        string :customer_name,
          description: "Full name of the customer who will receive the service. Examples: 'Juan Dela Cruz', 'Maria'.",
          required: false

        string :customer_code,
          description: "Customer code if explicitly mentioned in the message (e.g. C-ABC, CXYZ).",
          required: false

        array :service_names,
          description: "List of services or treatments mentioned in the message. " \
                       "Examples: 'haircut', 'massage', 'manicure', 'hair color', 'pedicure'. " \
                       "Always extract these even if only one is mentioned.",
          required: false do
          string :service
        end

        string :provider_name,
          description: "Full or partial name of the staff member, barber, masseuse, or " \
                       "provider who will perform the service. Examples: 'John', 'John Santos'.",
          required: false
      end
    end
  end
end
