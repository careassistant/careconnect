# frozen_string_literal: true

require "json"

module Assistant
  module AI
    class IntentClassifier
      INTENTS = %i[
        create_customer update_customer find_customer
        queue_customer  walk_in_session finish_session
        add_order       remove_order    issue_invoice
        out_of_scope
      ].freeze

      SYSTEM_PROMPT = <<~PROMPT.freeze
        Classify the user message into one or more intents from this list:
        #{INTENTS.join(" | ")}

        Single intent: return { "intent": "<value>" }
        Multiple intents: return { "intent": "multi", "intents": ["<value>", "<value>"] }
        Out of scope (delete, export, payment capture, etc.): { "intent": "out_of_scope" }

        Respond with JSON only.
      PROMPT

      def self.classify(user_message)
        llm = RubyLLM.chat(
          model: "mistral-small-latest",
          provider: :mistral,
          assume_model_exists: true
        )
        llm.add_message(role: :system, content: SYSTEM_PROMPT)
        response = llm.ask(user_message)
        parse(response.content)
      end

      def self.parse(content)
        data = JSON.parse(content)
        if data["intent"] == "multi"
          valid = (Array(data["intents"]).map(&:to_sym) & INTENTS) - [:out_of_scope]
          { intent: :multi, intents: valid }
        else
          intent = data["intent"].to_s.to_sym
          { intent: INTENTS.include?(intent) ? intent : :out_of_scope }
        end
      rescue JSON::ParserError
        { intent: :out_of_scope }
      end
    end
  end
end
