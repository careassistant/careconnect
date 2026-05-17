# frozen_string_literal: true

module Assistant
  module AI
    module FieldExtractor
      class FinishSessionSchema < RubyLLM::Schema
        SYSTEM_PROMPT = <<~PROMPT
          You extract fields from a request to FINISH an in-progress session
          at a salon/barbershop/spa. The user wants to end the current session
          for a customer.

          Extract:
            - session_code OR customer_code OR customer_name (one is required)
        PROMPT

        string :session_code,
          description: "Event/session code (queue_id) if explicitly mentioned.",
          required: false

        string :customer_code,
          description: "Customer code (e.g. C-ABC) if mentioned.",
          required: false

        string :customer_name,
          description: "Customer name if neither session nor customer code is given.",
          required: false
      end
    end
  end
end
