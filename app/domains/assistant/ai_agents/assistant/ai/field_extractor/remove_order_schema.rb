module Assistant
  module AI
    module FieldExtractor
      class RemoveOrderSchema < RubyLLM::Schema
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
