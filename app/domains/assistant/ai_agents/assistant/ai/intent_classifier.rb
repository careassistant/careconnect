# frozen_string_literal: true

require "json"

module Assistant
  module AI
    module IntentClassifier
      module_function

      # Strip Markdown code fences (```json ... ```) the LLM may wrap output in.
      FENCE_RE = /\A\s*```(?:json)?\s*\n?(.*?)\n?\s*```\s*\z/m

      INTENTS = %i[
        create_customer
        update_customer
        find_customer
        queue_customer
        walk_in_session
        finish_session
        add_order
        remove_order
        issue_invoice
        overview
        out_of_scope
      ].freeze

      class ChatAgent < RubyLLM::Agent
        instructions <<~PROMPT.freeze
          Classify a staff message at a salon, barbershop, or spa into one or more
          intents from this list:
          #{INTENTS.join(" | ")}

          Intent semantics:
            - walk_in_session: starting a service session for a walk-in customer.
              Implies auto-creating the customer record if they are new. Phrases
              like "start a haircut session for Juan" or "start session with Maria
              for John" are SINGLE walk_in_session intents — not multi.
            - create_customer: explicit customer creation only (no session).
              Phrases like "create a customer named Juan" or "register Maria as a
              new customer". Do NOT classify as create_customer when a session is
              being started in the same message.
            - queue_customer: add a customer to the waiting list without starting
              the session yet.
            - finish_session: end a currently-running session.
            - add_order / remove_order: modify an existing order.
            - issue_invoice: generate an invoice for an order.
            - find_customer / update_customer: look up or edit a customer.
            - overview: a request for a daily operational summary or dashboard
              snapshot. Phrases like "how's today going", "show today's summary",
              "what's the queue", "daily overview", "what's happening today", "report" all
              classify as overview.
            - out_of_scope: delete records, export data, capture payment, refunds.

          Single intent: json return { "intent": "<value>" }
          Multiple intents (truly independent operations in one message): json return { "intent": "multi", "intents": ["<value>", "<value>"] }
          Out of scope: json return { "intent": "out_of_scope" }

          Output raw JSON only. Do NOT wrap in markdown code fences.
        PROMPT
      end

      def classify(user_message)
        response = ChatAgent.chat.ask(user_message)
        parse(response.content)
      end

      def parse(content)
        unfenced = content.to_s.match(FENCE_RE) { |m| m[1] } || content.to_s
        data     = JSON.parse(unfenced)

        if data["intent"] == "multi"
          valid = (Array(data["intents"]).map(&:to_sym) & INTENTS) - [:out_of_scope]
          {intent: :multi, intents: valid}
        else
          intent = data["intent"].to_s.to_sym
          {intent: INTENTS.include?(intent) ? intent : :out_of_scope}
        end
      rescue JSON::ParserError
        {intent: :out_of_scope}
      end
    end
  end
end
