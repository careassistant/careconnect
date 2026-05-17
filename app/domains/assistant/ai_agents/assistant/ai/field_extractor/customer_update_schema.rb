# frozen_string_literal: true

module Assistant
  module AI
    module FieldExtractor
      class CustomerUpdateSchema < RubyLLM::Schema
        SYSTEM_PROMPT = <<~PROMPT
          You extract fields from a request to update an existing customer
          record at a salon/barbershop/spa.

          Extract:
            - customer_code OR customer_name: who is being updated
            - attribute: one of name, email, contact_number
            - value: the new value
        PROMPT

        string :customer_code,
          description: "Customer code (e.g. C-ABC) of the customer being updated, if mentioned.",
          required: false

        string :customer_name,
          description: "Name of the customer being updated, if the code is not given.",
          required: false

        string :attribute,
          description: "Which attribute to change. One of: name, email, contact_number.",
          required: false

        string :value,
          description: "The new value for the attribute.",
          required: false
      end
    end
  end
end
