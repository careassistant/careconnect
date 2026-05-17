# frozen_string_literal: true

module Assistant
  module AI
    module FieldExtractor
      class CustomerCreateSchema < RubyLLM::Schema
        SYSTEM_PROMPT = <<~PROMPT
          You extract fields from a request to create a new customer record at a
          salon/barbershop/spa. The user message is from staff describing the
          customer's name and optionally contact details.

          Extract:
            - full_name: the customer's name
            - contact_number: phone if mentioned (any format)
            - email: email if mentioned

          Only include fields explicitly present in the message.
        PROMPT

        string :full_name,
          description: "Full name of the customer to create. Example: 'Juan Dela Cruz'.",
          required: false

        string :contact_number,
          description: "Customer phone number if explicitly provided (digits, may include +country code and dashes).",
          required: false

        string :email,
          description: "Customer email address if explicitly provided.",
          required: false
      end
    end
  end
end
