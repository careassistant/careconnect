# frozen_string_literal: true

module Assistant
  module AI
    module FieldExtractor
      class SessionSchema < RubyLLM::Schema
        string :customer_name, description: "Full name of the customer mentioned in the message", required: false
        string :customer_code, description: "Customer code (e.g. C-ABC, CXYZ) if mentioned", required: false
        array :service_names, description: "List of services requested (e.g. haircut, massage)", required: false do
          string :service
        end
        string :provider_name, description: "Name of the provider/staff member mentioned", required: false
      end

      SYSTEM_PROMPT = <<~PROMPT
        Extract session booking fields from the user message.
        Return only the fields that are explicitly mentioned.
        Leave fields empty if they are not mentioned in the message.
      PROMPT

      def self.extract_session_fields(user_message)
        chat = RubyLLM.chat(
          model: "mistral-small-latest",
          provider: :mistral,
          assume_model_exists: true
        )
        chat.add_message(role: :system, content: SYSTEM_PROMPT)
        raw  = chat.with_schema(SessionSchema).ask(user_message).content

        data = raw.is_a?(String) ? JSON.parse(raw) : raw
        data = data.transform_keys(&:to_sym)

        # Flatten service_names: schema returns array of objects [{service: "haircut"}]
        if data[:service_names].is_a?(Array)
          data[:service_names] = data[:service_names].filter_map do |item|
            item.is_a?(Hash) ? (item["service"] || item[:service]) : item
          end
        end

        data
      rescue JSON::ParserError
        {}
      end
    end
  end
end
