module Assistant
  module AI
    module FieldExtractor
      class QueueCustomerSchema < RubyLLM::Schema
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
