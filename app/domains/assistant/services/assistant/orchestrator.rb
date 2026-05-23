# frozen_string_literal: true

module Assistant
  # Turn driver for v3.
  #
  # Pipeline:
  #   1. Short-circuit on bare "no" when a dispatch is open → close it.
  #   2. Classify the message (Mistral). On :out_of_scope short-circuit
  #      with the fixed refusal — no DeepSeek call.
  #   3. Resolve or create a DispatchAgent child chat for this category.
  #      If the dispatch exceeds MAX_DISPATCH_TURNS, close and bail.
  #   4. Ask the DispatchAgent for a structured response (done/confirmation/pending).
  #   5. If done → run ActorAgent with the dispatch-proposed tools (write-gated).
  #      If confirmation/pending → echo the confirmation message to the user.
  #      Otherwise → emit PARSE_FAILURE_REPLY.
  class Orchestrator < ApplicationBase
    NEGATIVE_REPLY      = "Okay, cancelled."
    MAX_DISPATCH_TURNS  = 10
    ITERATION_CAP_REPLY = "I'm having trouble narrowing this down — could you restate the request?"
    PARSE_FAILURE_REPLY = "I didn't catch that — could you restate the request?"

    def call(chat:, message:)
      chat.add_message(role: :user, content: message)

      if ConfirmGate.negative?(message) && dispatch_open?(chat)
        close_dispatch!(chat)
        return chat.add_message(role: :assistant, content: NEGATIVE_REPLY)
      end

      run_pipeline(chat: chat, message: message)
    end

    private

    # rubocop:disable Metrics/MethodLength
    def run_pipeline(chat:, message:)
      category = resolve_category(chat, message)
      if category == :out_of_scope
        close_dispatch!(chat)
        return chat.add_message(role: :assistant, content: PromptBuilder::OUT_OF_SCOPE_REPLY)
      end

      gate          = ConfirmGate.evaluate(chat, message)
      chat_dispatch = resolve_chat_dispatch(chat, category)

      if dispatch_user_turns(chat_dispatch) >= MAX_DISPATCH_TURNS
        chat_dispatch.status_closed!
        return chat.add_message(role: :assistant, content: ITERATION_CAP_REPLY)
      end

      prior_status  = previous_dispatch_status(chat_dispatch)
      dispatch_resp = chat_dispatch.ask(message)
      parsed        = ParsedDispatchResponse.from(dispatch_resp)

      route_dispatch(
        chat: chat,
        category: category,
        gate: gate,
        prior_status: prior_status,
        parsed: parsed,
        chat_dispatch: chat_dispatch
      )
    end
    # rubocop:enable Metrics/MethodLength

    def route_dispatch(chat:, category:, gate:, prior_status:, parsed:, chat_dispatch:)
      case parsed.status
      when "done"
        run_actor(
          chat: chat,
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
            message: parsed.confirmation_message,
            status: :ephemeral
          }.to_json
        )
        run_actor(
          chat: chat,
          category: category,
          gate: gate,
          prior_status: prior_status,
          parsed: parsed,
          chat_dispatch: chat_dispatch
        )
      when "confirmation", "pending"
        chat.add_message(role: :assistant, content: parsed.confirmation_message)
      else
        chat.add_message(role: :assistant, content: PARSE_FAILURE_REPLY)
      end
    end

    def run_actor(chat:, category:, gate:, prior_status:, parsed:, chat_dispatch:)
      transaction do
        allowed    = compute_allowed_writes(
          named: parsed.tool_names,
          category: category,
          gate: gate,
          prior_status: prior_status
        )
        actor_chat = ActorAgent.create_agent!(
          parent: chat,
          category: category,
          tool_whitelist: allowed
        )
        actor_resp = actor_chat.ask(parsed.prompt)
        actor_chat.status_closed!
        chat_dispatch.status_closed!
        chat.add_message(role: :assistant, content: actor_resp.content)
      end
    end

    # Skip the classifier on bare affirmatives or numbered option picks when a
    # dispatch is in progress — inherit the dispatch category so "yes" or "1"
    # continues the prior flow rather than being misclassified.
    def resolve_category(chat, message)
      if dispatch_open?(chat) && (ConfirmGate.affirmative?(message) || ConfirmGate.option_pick?(message))
        dispatch_category(chat) || CategoryClassifier.classify(message)
      else
        CategoryClassifier.classify(message)
      end
    end

    def dispatch_category(chat)
      id  = chat.children.status_open.where(agent: DispatchAgent.name).ids.first
      return nil unless id

      raw = Assistant::Chat.find(id).ai_session["category"]
      raw.present? ? raw.to_sym : nil
    end

    def pending_dispatch_agent(chat, category)
      id = chat.children.status_open.where(agent: DispatchAgent.name).ids.first
      DispatchAgent.find(id, category: category) if id.present?
    end

    def resolve_chat_dispatch(chat, category)
      pending_dispatch_agent(chat, category) || begin
        agent = DispatchAgent.create_agent!(parent: chat, category: category)
        agent.update!(ai_session: agent.ai_session.merge("category" => category.to_s))
        agent
      end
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

      # ruby_llm structured-output responses store the JSON Hash in content_raw;
      # msg.content can be blank in that case. Prefer content_raw when it's a Hash.
      payload = msg.content_raw.is_a?(Hash) ? msg.content_raw : msg.content
      parsed  = Assistant::ParsedDispatchResponse.from_content(payload)
      return nil unless %w[confirmation pending done].include?(parsed.status)

      parsed.status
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

    def transaction(...)
      ActiveRecord::Base.transaction(...)
    end
  end
end
