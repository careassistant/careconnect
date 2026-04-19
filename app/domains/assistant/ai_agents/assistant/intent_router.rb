# frozen_string_literal: true

module Assistant
  class IntentRouter
    ACTIVE_STATUSES = ["need_feedback", "waiting_confirmation", "need feedback", "waiting confirmation"].freeze

    MOE_TOOL_MAP = {
      calendar: ->(chat) { Calendar::SubAgentTool.new(chat:) },
      commerce: ->(chat) { Commerce::SubAgentTool.new(chat:) },
      conversational: ->(chat) { ConversationalSubAgentTool.new(chat:) }
    }.freeze

    def initialize(chatai, message)
      @chatai  = chatai
      @message = message
    end

    def routed?
      result = IntentClassifier.classify(@message)
      return false unless result.confident?
      return false unless MOE_TOOL_MAP.key?(result.domain)
      return false if active_conversation?
      return false if paused_plan?
      return false if calendar_walk_in?(result.domain)

      @classification = result
      true
    end

    def execute
      tool = MOE_TOOL_MAP[@classification.domain].call(@chatai)
      tool.execute(query: @message, query_state: "initialise")
      log_routing
    end

    private

    def active_conversation?
      @chatai.children
        .where(status: [:open, :active])
        .messages.by("assistant")
        .where(status: ACTIVE_STATUSES).any?
    end

    def paused_plan?
      return false unless defined?(Assistant::ExecutionPlan)

      Assistant::ExecutionPlan.exists?(chat: @chatai, status: :paused)
    end

    def calendar_walk_in?(domain)
      domain == :calendar &&
        @message.match?(/\bstart\b.+\bsession\b/i) &&
        !@message.match?(/#(?![PC])[A-Za-z0-9]{4,}/i)
    end

    def parse_content(message)
      raw = message.content_raw
      return raw if raw.is_a?(Hash)

      JSON.parse(message.content.to_s)
    rescue JSON::ParserError
      {}
    end

    def log_routing
      Rails.logger.info(
        "[MoE] path=moe domain=#{@classification.domain} " \
        "score=#{@classification.score.round(4)} margin=#{@classification.margin.round(4)} " \
        "account_id=#{@chatai.account_id}"
      )
    end
  end
end
