module Assistant
  module AI
    module FieldExtractor
      class FinishSessionSchema < RubyLLM::Schema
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
