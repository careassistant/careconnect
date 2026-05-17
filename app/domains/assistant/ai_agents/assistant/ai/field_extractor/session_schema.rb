module Assistant
  module AI
    module FieldExtractor
      class SessionSchema < RubyLLM::Schema
        string :customer_name,
          description: "Full name of the customer who will receive the service. Examples: 'Juan Dela Cruz', 'Maria'.",
          required: false
        string :customer_code,
          description: "Customer code if explicitly mentioned in the message (e.g. C-ABC, CXYZ).",
          required: false
        array :service_names,
          description: "List of services or treatments mentioned in the message. Examples: 'haircut', 'massage', 'manicure', 'hair color', 'pedicure'. Always extract these even if only one is mentioned.",
          required: false do
          string :service
        end
        string :provider_name,
          description: "Full or partial name of the staff member, barber, masseuse, or provider who will perform the service. Examples: 'John', 'John Santos'.",
          required: false
      end
    end
  end
end
