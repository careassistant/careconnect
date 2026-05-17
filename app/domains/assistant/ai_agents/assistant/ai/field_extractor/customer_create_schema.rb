module Assistant
  module AI
    module FieldExtractor
      class CustomerCreateSchema < RubyLLM::Schema
        string :full_name,
          description: "Full name of the customer to create. Example: 'Juan Dela Cruz'.",
          required: false
        string :contact_number,
          description: "Customer phone number if explicitly provided (digits, may include +country code and dashes).",
          required: false
        string :email,
          description: "Customer email address if explicitly provided.",
          required: false
      end
    end
  end
end
