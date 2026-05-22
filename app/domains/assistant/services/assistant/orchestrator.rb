# frozen_string_literal: true

module Assistant
  # Turn driver for v3.
  #
  # Pipeline:
  #   1. Short-circuit on bare "no" when a pending action exists.
  #   2. Classify the message (Mistral). On :out_of_scope short-circuit
  #      with the fixed refusal — no DeepSeek call.
  #   3. If a pending action exists and the user replied affirmatively,
  #      inherit the pending category (skip classifier ambiguity on
  #      bare "yes") and open the gate.
  #   4. Instantiate the OrchestratorAgent via `.find(chat.id, ...)`
  #      (NOT `.new`) to work around the ruby_llm 1.14.1 tool-leak bug:
  #      `Assistant::Chat#to_llm` caches the `RubyLLM::Chat` and
  #      `apply_tools` early-returns on empty lists. `.find` reloads
  #      the AR record fresh so `apply_configuration` runs cleanly.
  #   5. Post-process the response: clear pending if a write tool fired
  #      or the gate just executed; set pending if the assistant asked
  #      for confirmation; otherwise clear.
  #   6. Broadcast the assistant reply.
  class Orchestrator < ApplicationBase
    NEGATIVE_REPLY = "Okay, cancelled."

    def call(chat:, message:)
      if ConfirmGate.negative?(message) && SessionStore.pending?(chat)
        SessionStore.clear_pending(chat)
        return Broadcaster.push(chat, NEGATIVE_REPLY)
      end

      category = resolve_category(chat, message)
      if category == :out_of_scope
        SessionStore.clear_pending(chat)
        return Broadcaster.push(chat, PromptBuilder::OUT_OF_SCOPE_REPLY)
      end

      gate = resolve_gate(category, chat, message)

      chat_dispatch = resolve_chat_dispatch(chat, category)

      response = chat_dispatch.ask(message)
      response = execute_actor_agent(chat, category, response) if response.content["status"] == "done"

      update_pending(chat: chat, response: response, category: category, gate: gate)
      response
    end

    def call2(chat:, message:)
      if ConfirmGate.negative?(message) && SessionStore.pending?(chat)
        SessionStore.clear_pending(chat)
        return Broadcaster.push(chat, NEGATIVE_REPLY)
      end

      category = resolve_category(chat, message)
      if category == :out_of_scope
        SessionStore.clear_pending(chat)
        return Broadcaster.push(chat, PromptBuilder::OUT_OF_SCOPE_REPLY)
      end

      gate    = resolve_gate(category, chat, message)
      pending = pending_summary(chat)

      agent    = OrchestratorAgent.find(
        chat.id,
        category: category,
        gate: gate,
        pending_summary: pending
      )
      response = agent.ask(message)

      update_pending(chat: chat, response: response, category: category, gate: gate)
      response
    end

    private

    # Skip the classifier on bare affirmatives or numbered option picks when a
    # pending action exists — inherit the pending category so "yes" or "1"
    # continues the prior flow rather than being misclassified.
    def resolve_category(chat, message)
      pending_cat = pending_category(chat)
      if pending_cat && (ConfirmGate.affirmative?(message) || ConfirmGate.option_pick?(message))
        return pending_cat
      end

      CategoryClassifier.classify(message)
    end

    def resolve_gate(category, chat, message)
      if category == :report
        :closed   # reports are read-only; gate evaluation is unnecessary
      else
        ConfirmGate.evaluate(chat, message)
      end
    end

    def pending_summary(chat)
      return nil unless chat.ai_session.is_a?(Hash)

      chat.ai_session.dig("pending_action", "summary")
    end

    def pending_category(chat)
      return nil unless chat.ai_session.is_a?(Hash)

      raw = chat.ai_session.dig("pending_action", "category")
      raw.present? ? raw.to_sym : nil
    end

    def update_pending(chat:, response:, category:, gate:)
      if write_tool_fired?(response)
        SessionStore.clear_pending(chat)
      elsif gate == :open
        SessionStore.clear_pending(chat)
      elsif ConfirmGate.confirmation_request?(response.content.to_s)
        SessionStore.set_pending(chat, summary: response.content.to_s, category: category.to_s)
      else
        SessionStore.clear_pending(chat)
      end
    end

    def write_tool_fired?(response)
      tool_calls = extract_tool_calls(response)
      return false if tool_calls.empty?

      tool_calls.any? do |tc|
        name  = extract_tool_name(tc)
        klass = name && ToolRegistry::TOOL_CLASSES[name.to_sym]
        klass&.write?
      end
    end

    def extract_tool_calls(response)
      if response.respond_to?(:assistant_tool_calls)
        Array(response.assistant_tool_calls)
      elsif response.respond_to?(:tool_calls)
        Array(response.tool_calls)
      else
        []
      end
    end

    def extract_tool_name(tool_call)
      return tool_call.name if tool_call.respond_to?(:name) && !tool_call.is_a?(Hash)
      return tool_call["name"] if tool_call.is_a?(Hash) && tool_call["name"]
      return tool_call[:name] if tool_call.is_a?(Hash) && tool_call[:name]

      nil
    end

    def pending_dispatch_agent(chat, category)
      id = chat.children.status_open.where(agent: DispatchAgent.name).ids.first
      DispatchAgent.find(id, category: category) if id.present?
    end

    def execute_actor_agent(chat, category, response)
      dispatched_prompt = response.content["prompt"]
      chat_actor        = Assistant::ActorAgent.create_agent!(parent: chat, category: category)
      chat_actor.ask(dispatched_prompt).tap { chat_actor.status_closed! }
    end

    def resolve_chat_dispatch(chat, category)
      pending_dispatch_agent(chat, category) || DispatchAgent.create_agent!(parent: chat, category: category)
    end

    def dispatch_open?(chat)
      chat.children.status_open.exists?(agent: DispatchAgent.name)
    end

    def close_dispatch!(chat)
      chat.children.status_open.where(agent: DispatchAgent.name).find_each(&:status_closed!)
    end

    def dispatch_user_turns(chat_dispatch)
      chat_dispatch.assistant_messages.where(role: "user").count
    end

    def previous_dispatch_status(chat_dispatch)
      msg = chat_dispatch.assistant_messages.where(role: "assistant").order(:created_at).last
      return nil unless msg

      parsed = Assistant::ParsedDispatchResponse.from_content(msg.content)
      return nil unless %w[confirmation pending done].include?(parsed.status)

      parsed.status
    end

    # Returns the tool classes ActorAgent is allowed to call for this turn.
    #
    # Safety floor: write tools are only included when BOTH of the following
    # hold simultaneously:
    #   1. prior_status == "confirmation" — the prior dispatch turn asked the
    #      user to confirm a write action.
    #   2. gate == :open — the current user message is regex-affirmative
    #      (i.e. ConfirmGate.evaluate returned :open).
    #
    # In all other cases writes are stripped, leaving only the read tools
    # from the named intersection.
    #
    # Additionally, only tools explicitly named by the dispatch response
    # (the `named` array) are returned, intersected with the category
    # whitelist. Unknown tool names are silently ignored.
    def compute_allowed_writes(named:, category:, gate:, prior_status:)
      full         = Assistant::ToolRegistry.for(category: category, gate: :open)
      named_syms   = Array(named).filter_map { |n| n&.to_s&.to_sym }.to_set
      class_to_sym = Assistant::ToolRegistry::TOOL_CLASSES.invert
      named_set    = full.select { |klass| named_syms.include?(class_to_sym[klass]) }

      return named_set.reject(&:write?) unless prior_status == "confirmation" && gate == :open

      named_set
    end
  end
end
