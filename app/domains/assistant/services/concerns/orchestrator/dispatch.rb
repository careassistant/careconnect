# frozen_string_literal: true

module Assistant
  module Orchestrator::Dispatch # rubocop:disable Style/ClassAndModuleChildren
    extend ActiveSupport::Concern

    PARSE_FAILURE_REPLY = "I didn't catch that — could you restate the request?"

    def route_dispatch(category:, gate:, prior_status:, parsed:, chat_dispatch:)
      case parsed.status
      when "done"
        run_actor(
          category: category,
          gate: gate,
          prior_status: prior_status,
          parsed: parsed,
          chat_dispatch: chat_dispatch
        )

      when "auto"
        chat.add_message(
          role: :assistant,
          content: {
            status: :ephemeral,
            message: parsed.confirmation_message
          }.to_json
        )
        run_actor(
          category: category,
          gate: gate,
          prior_status: prior_status,
          parsed: parsed,
          chat_dispatch: chat_dispatch
        )

      when "confirmation", "pending"
        set_awaiting!(category, parsed.status)
        chat.add_message(
          role: :assistant,
          content: {
            status: :confirmation,
            message: parsed.confirmation_message,
            options: parsed.options
          }.to_json
        )

      when "unfulfilled"
        SessionStore.clear(chat)
        chat.add_message(
          role: :assistant,
          content: {
            status: :done,
            message: parsed.confirmation_message
          }.to_json
        )
      else
        chat.add_message(
          role: :assistant,
          content: {
            status: :failure,
            message: PARSE_FAILURE_REPLY
          }.to_json
        )
      end
    end

    def pending_dispatch_agent(category)
      id = chat.children.status_open.where(agent: DispatchAgent.name).ids.first
      DispatchAgent.find(id, category: category) if id.present?
    end

    def resolve_chat_dispatch(category)
      pending_dispatch_agent(category) || DispatchAgent.create_agent!(parent: chat, category: category)
    end

    def close_dispatch!
      chat.children.status_open.where(agent: DispatchAgent.name).find_each(&:status_closed!)
    end

    def dispatch_user_turns(chat_dispatch)
      chat_dispatch.messages.where(role: "user").count
    end

    # Returns the tool classes ActorAgent is allowed to call for this turn.
    #
    # Trusted write tools (trusted? == true) always pass through — no gate needed.
    # Non-trusted write tools require BOTH of the following simultaneously:
    #   1. prior_status == "confirmation" — the prior dispatch turn asked the
    #      user to confirm a write action.
    #   2. gate == :open — the current user message is regex-affirmative
    #      (i.e. ConfirmGate.evaluate returned :open).
    #
    # In all other cases non-trusted writes are stripped, leaving only read
    # tools and any trusted writes from the named intersection.
    #
    # Only tools explicitly named by the dispatch response (the `named` array)
    # are returned, intersected with the category whitelist. Unknown tool names
    # are silently ignored.
    def compute_allowed_writes(named:, category:, gate:, prior_status:)
      full         = Assistant::ToolRegistry.for(category: category, gate: :open)
      named_syms   = Array(named).filter_map { |n| n&.to_s&.to_sym }.to_set
      class_to_sym = Assistant::ToolRegistry::TOOL_CLASSES.invert
      named_set    = full.select { |klass| named_syms.include?(class_to_sym[klass]) }

      gate_open = prior_status == "confirmation" && gate == :open
      return named_set.reject { |klass| klass.write? && !klass.trusted? } unless gate_open

      named_set
    end
  end
end
