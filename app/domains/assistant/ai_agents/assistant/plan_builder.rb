# app/domains/assistant/ai_agents/assistant/plan_builder.rb
# frozen_string_literal: true

module Assistant
  class PlanBuilder
    VALID_DOMAINS = %w[customer provider calendar commerce conversational].freeze

    DOMAIN_CAPABILITIES = {
      "customer" => Customer::ChatAgent::CAPABILITIES,
      "provider" => Provider::ChatAgent::CAPABILITIES,
      "calendar" => Calendar::ChatAgent::CAPABILITIES,
      "commerce" => Commerce::ChatAgent::CAPABILITIES,
      "conversational" => ConversationalAgent::CAPABILITIES
    }.freeze

    # Allowed intent verbs per domain — used by validate! to reject plan steps
    # whose intent is outside the domain's actual capabilities (e.g., a step
    # asking the Provider domain to "create" a record when Provider is search-only).
    # Match is case-insensitive substring containment against the step's intent string.
    DOMAIN_INTENT_VERBS = {
      "customer" => %w[find search retrieve lookup create update].freeze,
      "provider" => %w[find search retrieve lookup].freeze,
      "calendar" => %w[queue waitlist waiting in_session start finish session enqueue overview].freeze,
      "commerce" => %w[add remove void finalize checkout cancel adjustment].freeze,
      "conversational" => %w[summary status overview report dashboard greeting greet].freeze
    }.freeze

    class InvalidPlanError < StandardError; end
    class CommerceTerminalViolation < StandardError; end

    def initialize(chat:, user_message:)
      @chat         = chat
      @user_message = user_message
    end

    def call
      raw    = query_llm
      parsed = parse(raw)
      validate!(parsed)
      ExecutionPlan.create!(
        chat: @chat,
        account: @chat.account,
        status: :pending,
        steps: normalize(parsed)
      )
    end

    private

    def query_llm
      llm = RubyLLM.chat(
        model: "mistral-small-latest",
        provider: :mistral,
        assume_model_exists: true
      )
      llm.with_schema(PlanSchema).ask(planning_prompt).content
    end

    def planning_prompt
      capabilities = DOMAIN_CAPABILITIES.map do |domain, caps|
        "- #{domain}: #{caps.join("; ")}"
      end.join("\n")

      <<~PROMPT
        You are a workflow planner. Break the following user request into an ordered list
        of sub-agent steps. Each step targets exactly one domain.

        Available domains and capabilities:
        #{capabilities}

        Code format conventions:
        - Provider code starts with "P" (e.g. PAAAA, P-XYZ)
        - Customer code starts with "C" (e.g. CBBBB, C-XYZ)
        - Queue ID starts with "Q" (e.g. QCCC1)
        - Order receipt number follows the format ORD-YYYY-NNNN (e.g. ORD-2026-0001)
        Use the correct prefix when generating queries.

        Self-contained query requirement:
        Each plan step's `query` field MUST include all codes/IDs needed for that step.
        Do NOT rely on prior-step output substitution — the executor does NOT perform
        code substitution between steps. If step 1 (find Maria) returns code C-ABC,
        step 2 (queue Maria) must generate its own query text that includes C-ABC
        ("queue C-ABC"); if step 2 says "queue Maria" without the code, the Calendar
        sub-agent will need to re-resolve the name and may fail.

        Rules:
        - commerce steps are always terminal: no other step may declare a dependency on
          them. This is because commerce tools halt with structured JSON the orchestrator
          returns directly to the user — there is no follow-up step after a commerce call.
        - Use step ids like step_1, step_2, etc.
        - dependencies is an array of step ids that must complete before this step runs.
        - An empty dependencies array means the step can run immediately.

        User request: #{@user_message}
      PROMPT
    end

    def parse(raw)
      parsed = raw.is_a?(String) ? JSON.parse(raw) : raw
      parsed["steps"] || parsed
    rescue JSON::ParserError => e
      raise InvalidPlanError, "LLM returned unparseable JSON: #{e.message}"
    end

    def validate!(steps)
      steps.each do |step|
        unless VALID_DOMAINS.include?(step["domain"])
          raise InvalidPlanError, "Unknown domain '#{step["domain"]}' in step #{step["id"]}"
        end

        validate_intent!(step)
      end

      commerce_ids = steps.select { |s| s["domain"] == "commerce" }.pluck("id")
      steps.each do |s|
        next unless s["dependencies"].to_a.intersect?(commerce_ids)

        raise CommerceTerminalViolation,
          "Step #{s["id"]} depends on a commerce step — commerce must be terminal"
      end
    end

    def validate_intent!(step)
      intent  = step["intent"].to_s.downcase
      allowed = DOMAIN_INTENT_VERBS[step["domain"]] || []
      return if allowed.empty?
      return if allowed.any? { |verb| intent.include?(verb) }

      raise InvalidPlanError,
        "Plan step #{step["id"]} intent '#{step["intent"]}' is out of scope for the " \
        "#{step["domain"]} domain. Allowed verbs: #{allowed.join(", ")}"
    end

    def normalize(steps)
      steps.map do |s|
        s.merge(
          "status" => "pending",
          "result" => nil,
          "error" => nil,
          "dependencies" => s["dependencies"].to_a
        )
      end
    end
  end
end
