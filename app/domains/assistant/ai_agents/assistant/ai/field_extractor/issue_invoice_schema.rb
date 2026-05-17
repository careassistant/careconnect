# frozen_string_literal: true

module Assistant
  module AI
    module FieldExtractor
      class IssueInvoiceSchema < RubyLLM::Schema
        SYSTEM_PROMPT = <<~PROMPT
          You extract fields from a request to issue an invoice / finalize an
          order at a salon/barbershop/spa.

          Extract:
            - order_id OR customer_code OR customer_name (one is required)
        PROMPT

        string :order_id,
          description: "Order ID if mentioned.",
          required: false

        string :customer_code,
          description: "Customer code if mentioned.",
          required: false

        string :customer_name,
          description: "Customer name if the code is not given.",
          required: false
      end
    end
  end
end
