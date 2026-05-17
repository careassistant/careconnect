module Assistant
  module AI
    module FieldExtractor
      class IssueInvoiceSchema < RubyLLM::Schema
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
