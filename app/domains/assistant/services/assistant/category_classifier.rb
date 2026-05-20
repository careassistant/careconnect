# frozen_string_literal: true

module Assistant
  class CategoryClassifier
    CATEGORIES = %i[customer_ops session_ops multi out_of_scope].freeze

    SYSTEM_PROMPT = <<~PROMPT
      Classify the user's request into ONE category:

      - customer_ops:  Create / update / find customers.
                       Examples: "add John", "update Alice's phone", "find Bob"
      - session_ops:   Walk-in sessions, queue, providers, services, viewing queue.
                       Examples: "walk-in John with Alice", "finish S-ABC",
                                 "queue Carl", "who's waiting?"
      - multi:         Spans both customer_ops AND session_ops.
                       Examples: "add John and queue him",
                                 "create Bob and start session with Alice"
      - out_of_scope:  Delete, payment capture, export, refund, anything else.

      Return ONLY the category via structured output.
    PROMPT

    class Schema < RubyLLM::Schema
      string :category, enum: CATEGORIES.map(&:to_s)
    end

    def self.classify(message)
      response = RubyLLM
        .chat(model: "mistral-small-latest", provider: :mistral, assume_model_exists: true)
        .with_instructions(SYSTEM_PROMPT)
        .with_schema(Schema)
        .ask(message)

      raw      = extract_category(response.content)
      category = raw.to_s.to_sym
      CATEGORIES.include?(category) ? category : :out_of_scope
    rescue => e
      Rails.logger.warn("[Assistant::CategoryClassifier] #{e.class}: #{e.message}")
      :out_of_scope
    end

    def self.extract_category(content)
      case content
      when Hash
        content[:category] || content["category"]
      when String
        JSON.parse(content)["category"]
      end
    end
    private_class_method :extract_category
  end
end
