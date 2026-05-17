# frozen_string_literal: true

module Assistant
  module AI
    module FieldExtractor
      class QueueCustomerSchema < RubyLLM::Schema
        SYSTEM_PROMPT = <<~PROMPT
          You extract fields from a request to queue a customer at a
          salon/barbershop/spa — adding them to the waiting list to be served
          by a provider later. This is NOT starting a session immediately
          (that's walk_in_session) — only queuing.

          Extract:
            - customer_code OR customer_name (one is required)
            - provider_name: the staff member to queue them with (if mentioned)
        PROMPT

        string :customer_code,
          description: "Customer code (e.g. C-ABC) if mentioned.",
          required: false

        string :customer_name,
          description: "Customer name if the code is not given.",
          required: false

        string :provider_name,
          description: "Provider/staff name the customer should be queued to.",
          required: false
      end
    end
  end
end
