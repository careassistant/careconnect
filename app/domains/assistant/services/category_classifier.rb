# frozen_string_literal: true

module Assistant
  class CategoryClassifier
    CATEGORIES = %i[customer_ops session_ops analytics lookup attendance_ops multi meta out_of_scope].freeze

    SYSTEM_PROMPT = <<~PROMPT
      Classify the user's request into ONE category:

      - customer_ops:  Create or update customers.
                       Examples: "add John", "update Alice's phone"
      - session_ops:   Walk-in sessions, queue, providers, services, finishing,
                       adding items/products to in-progress orders.
                       Examples: "walk-in John with Alice", "finish S-ABC",
                                 "queue Carl", "add hair gel x2 to order O-ABC"
      - analytics:     Operational status, summaries, stats, and any data
                       question over a time range, ranking/breakdown, or specific
                       records. Read-only — never writes. This INCLUDES measuring
                       or charting sessions (count, average duration, per-provider
                       or per-day breakdowns), any "chart/graph X" request, and
                       counting/listing/reporting CUSTOMERS over a range —
                       including the walk-in vs regular (patronage) split.
                       Examples: "report", "how's today going", "summary",
                                 "revenue this week", "top services by revenue",
                                 "busiest provider last month",
                                 "list Alice's sessions", "show unpaid invoices",
                                 "chart Bob's average session duration this week",
                                 "sessions per day this week",
                                 "report customers last week, walk-in vs regular",
                                 "list new customers this week"
                       Disambiguation vs session_ops: MEASURING or CHARTING
                       sessions is analytics; ACTING on a session (start, finish,
                       queue, add item) is session_ops.
                         "chart Bob's session duration this week" -> analytics
                         "finish Bob's session" -> session_ops
                       Disambiguation vs meta/customer_ops: REPORTING customers —
                       counts, sign-ups over a range, or the walk-in-vs-regular
                       split — is analytics; EXPLAINING what walk-in/regular MEANS
                       is meta; CREATING or UPDATING a customer is customer_ops.
                         "report walk-in vs regular customers last week" -> analytics
                         "what does walk-in vs regular mean?" -> meta
                         "add a new customer" -> customer_ops
      - lookup:        Read-only questions about the CURRENT STATE of ONE
                       specific entity — a customer, provider, service, product,
                       session, or the queue. No aggregation, no writes.
                       Examples: "find Bob", "look up customer John",
                                 "is Alice free?", "what's Bob's phone?",
                                 "who's in the queue?", "who's waiting?"
      - attendance_ops: Mark a provider's attendance for a day — late/tardy, or
                        unavailable (absent / sick / emergency leave).
                        Examples: "mark Jane late today", "Pedro came in late",
                                  "mark Jane absent today", "Pedro is sick",
                                  "Maria on emergency leave"
      - multi:         Spans two or more of customer_ops, session_ops, lookup,
                       or analytics.
                       Examples: "add John and queue him",
                                 "create Bob and give me today's stats"
      - meta:          Questions that ask you to EXPLAIN the platform or how to
                       use it, rather than to perform an action. Covers
                       capabilities/help, domain concepts (customer types,
                       patronage, queue, sessions, orders, codes), how-to
                       guidance, and business rules / policy.
                       Examples: "what can you do?", "help",
                                 "what are the types of customer?",
                                 "what does patronage mean?", "walk-in vs regular?",
                                 "how do I start a session?",
                                 "how do I mark a provider late?",
                                 "when is a concern raised?"
                       Disambiguation: a request that SEEKS AN EXPLANATION (no
                       specific entity to act on) is meta; a request to DO
                       something is an ops category.
                         "how do I start a session?" -> meta
                         "start a session for John with Alice" -> session_ops
                         "what are the types of customer?" -> meta
                         "find customer Bob" -> lookup
                         "update Bob's phone" -> customer_ops
      - out_of_scope:  Delete, payment capture, export, refund, anything else.

      Return ONLY the category via structured output.
    PROMPT

    class Schema < RubyLLM::Schema
      string :category, enum: CATEGORIES.map(&:to_s)
    end

    def self.classify(message)
      centroid_result = CentroidClassifier.classify(message)
      # A centroid `:multi` is a low-confidence TIE, not a real decision — and it
      # would otherwise route straight to the write lane without ever consulting
      # the LLM. Treat it as "uncertain" and defer to the LLM, which reasons about
      # intent (e.g. a patronage REPORT vs the walk-in-vs-regular CONCEPT) and
      # still returns :multi for a genuine multi-intent message.
      return centroid_result if centroid_result && centroid_result != :multi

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
