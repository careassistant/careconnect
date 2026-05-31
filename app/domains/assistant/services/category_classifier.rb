# frozen_string_literal: true

module Assistant
  class CategoryClassifier
    CATEGORIES = %i[customer_ops session_ops report attendance_ops multi meta out_of_scope].freeze

    SYSTEM_PROMPT = <<~PROMPT
      Classify the user's request into ONE category:

      - customer_ops:  Create / update / find customers.
                       Examples: "add John", "update Alice's phone", "find Bob"
      - session_ops:   Walk-in sessions, queue, providers, services, finishing,
                       adding items/products to in-progress orders.
                       Examples: "walk-in John with Alice", "finish S-ABC",
                                 "queue Carl", "who's waiting?",
                                 "add hair gel x2 to order O-ABC"
      - report:        Operational status, summary, "how's today going", stats,
                       daily report, dashboard. Read-only — never writes.
                       Examples: "report", "status update", "how's today going",
                                 "give me today's stats", "summary"
      - attendance_ops: Mark a provider's attendance for a day — late/tardy, or
                        unavailable (absent / sick / emergency leave).
                        Examples: "mark Jane late today", "Pedro came in late",
                                  "mark Jane absent today", "Pedro is sick",
                                  "Maria on emergency leave"
      - multi:         Spans both customer_ops AND session_ops AND/OR report.
                       Examples: "add John and queue him",
                                 "create Bob and give me today's stats"
      - meta:          Questions about the assistant itself — capabilities, help,
                       what it can do, how it works.
                       Examples: "what can you do?", "help", "what are your capabilities?"
      - out_of_scope:  Delete, payment capture, export, refund, anything else.

      Return ONLY the category via structured output.
    PROMPT

    class Schema < RubyLLM::Schema
      string :category, enum: CATEGORIES.map(&:to_s)
    end

    def self.classify(message)
      centroid_result = CentroidClassifier.classify(message)
      return centroid_result if centroid_result

      llm_classify(message)
    end

    def self.llm_classify(message)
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
    private_class_method :llm_classify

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
