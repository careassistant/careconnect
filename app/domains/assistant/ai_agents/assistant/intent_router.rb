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

      if calendar_walk_in?(result.domain)
        @walk_in = true
        return true
      end

      @classification = result
      true
    end

    def execute
      return walk_in_execute if @walk_in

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
        !@message.match?(/#Q[A-Za-z0-9]{4,}/i)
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

    # --- Walk-in orchestration ---

    def walk_in_execute
      service   = extract_service
      pro_code  = extract_provider_code
      cust_code = extract_customer_code_from_message

      cust_code ||= resolve_customer_from_name
      return unless cust_code

      instruction  = "Queue #{cust_code} and immediately start a #{service} session"
      instruction += " with #{pro_code}" if pro_code

      Calendar::SubAgentTool.new(chat: @chatai).execute(
        query: instruction,
        query_state: "initialise"
      )

      log_walk_in_routing(cust_code, pro_code)
    end

    def resolve_customer_from_name
      cust_name = extract_customer_name
      if cust_name.blank?
        @chatai.add_message(
          role: :assistant,
          content: "I need a customer name or code to start a walk-in session. " \
                   "Please provide a name (e.g., 'for John Doe') or a customer code (e.g., #CZ78J)."
        )
        return nil
      end

      cust_code = resolve_customer_code(cust_name)
      if cust_code.blank?
        @chatai.add_message(
          role: :assistant,
          content: "Could not find or create a customer matching '#{cust_name}'. " \
                   "Please check the name and try again."
        )
        return nil
      end

      cust_code
    end

    def extract_service
      # "start a/an [service] session"
      if (match = @message.match(/start\s+(?:a|an)\s+(.+?)\s+session/i))
        return match[1].strip
      end

      # "start [service] session" (no article)
      if (match = @message.match(/start\s+(.+?)\s+session/i))
        service = match[1].strip
        return service unless service.match?(/\A(?:a|an)\z/i)
      end
      nil
    end

    def extract_provider_code
      match = @message.match(/#(P[A-Za-z0-9]{4,})/i)
      match&.[](1)
    end

    def extract_customer_code_from_message
      match = @message.match(/#(C[A-Za-z0-9]{4,})/i)
      match&.[](1)
    end

    def extract_customer_name
      # "with [name] for [provider]" pattern
      match = @message.match(/\bwith\s+(.+?)\s+for\b/i)
      return match[1].strip if match

      # "for [name]" pattern (without a trailing #P code)
      match = @message.match(/\bfor\s+(.+?)(?:\s+#P[A-Za-z0-9]{4,})?$/i)
      return match[1].strip if match

      # Fallback: remove service pattern, codes, and common words
      cleaned = @message
        .gsub(/start\s+(?:a|an\s+)?(\w[\w\s]*?)\s+session/i, "")
        .gsub(/#[PCQ][A-Za-z0-9]{4,}/i, "")
        .gsub(/\bwith\b|\bfor\b/i, "")
        .gsub(/\s+/, " ")
        .strip

      cleaned.presence
    end

    def resolve_customer_code(cust_name)
      response = Customer::SubAgentTool.new(chat: @chatai).execute(
        query: "Find Customer #{cust_name}. If not found, " \
               "create a new Customer with the name #{cust_name} immediately — " \
               "do not ask for confirmation, this is a walk-in session start. [walk-in]",
        query_state: "initialise"
      )
      extract_code_from_customer_response(response)
    end

    def extract_code_from_customer_response(response)
      parsed = begin
        JSON.parse(response)
      rescue JSON::ParserError
        {}
      end

      return nil unless parsed["status"] == "done"

      # Try toon data first
      toon = parsed.dig("data", "toon")
      if toon.present?
        match = toon.match(/customer_code:\s*["']?(C[A-Za-z0-9]{3,})["']?/i)
        return match[1] if match

        match = toon.match(/\b(C[A-Za-z0-9]{3,})\b/)
        return match[1] if match
      end

      # Fallback: extract from message text
      msg   = parsed["message"]
      match = msg.match(/\b(C[A-Za-z0-9]*\d[A-Za-z0-9]*)\b/) if msg.present?
      match&.[](1)
    end

    def log_walk_in_routing(cust_code, pro_code)
      Rails.logger.info(
        "[MoE] path=walk_in domain=calendar cust_code=#{cust_code} " \
        "pro_code=#{pro_code || "none"} account_id=#{@chatai.account_id}"
      )
    end
  end
end
