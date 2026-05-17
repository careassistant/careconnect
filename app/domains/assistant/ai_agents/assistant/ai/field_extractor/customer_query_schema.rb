module Assistant
  module AI
    module FieldExtractor
      class CustomerQuerySchema < RubyLLM::Schema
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
