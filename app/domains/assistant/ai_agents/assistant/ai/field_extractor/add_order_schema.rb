# frozen_string_literal: true

module Assistant
  module AI
    module FieldExtractor
      class AddOrderSchema < RubyLLM::Schema
        SYSTEM_PROMPT = <<~PROMPT
          You extract fields from a request to add a line item to an existing
          order at a salon/barbershop/spa.

          Extract:
            - order_id OR customer_code OR customer_name (one is required)
            - item_kind: 'service' or 'product' (defaults to 'service')
            - item_name: the catalog item name to add
            - quantity: defaults to 1
        PROMPT

        string :order_id,
          description: "Order ID if explicitly mentioned (e.g. order #1042).",
          required: false

        string :customer_code,
          description: "Customer code if mentioned (e.g. C-ABC).",
          required: false

        string :customer_name,
          description: "Customer name if the code is not given.",
          required: false

        string :item_kind,
          description: "Either 'service' or 'product'. Default to service if not specified.",
          required: false

        string :item_name,
          description: "The service or product name to add (e.g. 'haircut', 'shampoo').",
          required: false

        string :quantity,
          description: "How many to add. Default 1 if not mentioned.",
          required: false
      end
    end
  end
end
