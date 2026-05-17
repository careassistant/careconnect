# frozen_string_literal: true

module Assistant
  module AI
    module FieldExtractor
      class CustomerQuerySchema < RubyLLM::Schema
        SYSTEM_PROMPT = <<~PROMPT
          You extract search criteria from a request to look up a customer at a
          salon/barbershop/spa. The user message asks to find a customer by
          code, name, or phone number.

          Extract whichever of these is mentioned:
            - customer_code: a code like C-ABC if explicitly written
            - customer_name: a name or partial name
            - contact_number: a phone number or partial number

          Only include fields explicitly present.
        PROMPT

        string :customer_code,
          description: "Customer code (e.g. C-ABC, CXYZ) if mentioned in the message.",
          required: false

        string :customer_name,
          description: "Customer name or partial name to search by.",
          required: false

        string :contact_number,
          description: "Phone number or partial number to search by.",
          required: false
      end
    end
  end
end
