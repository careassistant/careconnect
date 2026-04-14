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

        Rules:
        - commerce steps are always terminal: no other step may declare a dependency on them.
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
      end

      commerce_ids = steps.select { |s| s["domain"] == "commerce" }.pluck("id")
      steps.each do |s|
        next unless s["dependencies"].to_a.intersect?(commerce_ids)

        raise CommerceTerminalViolation,
          "Step #{s["id"]} depends on a commerce step — commerce must be terminal"
      end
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
