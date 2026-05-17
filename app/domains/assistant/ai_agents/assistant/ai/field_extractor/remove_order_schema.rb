# frozen_string_literal: true

module Assistant
  module AI
    module FieldExtractor
      class RemoveOrderSchema < RubyLLM::Schema
        SYSTEM_PROMPT = <<~PROMPT
          You extract fields from a request to remove a line item from an
          existing order at a salon/barbershop/spa.

          Extract:
            - order_id OR customer_code OR customer_name
            - item_name: the line item to remove
        PROMPT

        string :order_id,
          description: "Order ID if mentioned.",
          required: false

        string :customer_code,
          description: "Customer code if mentioned.",
          required: false

        string :customer_name,
          description: "Customer name if code not given.",
          required: false

        string :item_name,
          description: "Name of the item to remove from the order.",
          required: false
      end
    end
  end
end
