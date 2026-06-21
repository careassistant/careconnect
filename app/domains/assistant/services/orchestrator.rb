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
  class Orchestrator < ApplicationBase # rubocop:disable Metrics/ClassLength
    NEGATIVE_REPLY      = "Okay, cancelled."
    MAX_DISPATCH_TURNS  = 10
    ITERATION_CAP_REPLY = "I'm having trouble narrowing this down — could you restate the request?"
    PARSE_FAILURE_REPLY = "I didn't catch that — could you restate the request?"

    INVALID_ANSWER_REPLY =
      "I couldn't make sense of that reply — could you rephrase or pick one of the options I showed?"

    SLOW_RESPONSE_THRESHOLD = 45
    SLOW_RESPONSE_MESSAGE   = "Still working on it, hang tight…"

    AbortError     = Class.new(StandardError)
    InterruptError = Class.new(StandardError)

    option :chat
    option :previous_message, default: -> { chat.messages.by(:assistant).last }
    option :run_at, default: -> { Time.current.to_f }

    # rubocop:disable Metrics/MethodLength
    def call(message:)
      chat.add_message(role: :user, content: message)

      if ConfirmGate.negative?(message) && dispatch_open?
        close_dispatch!
        force_abort!
        return chat.add_message(
          role: :assistant,
          content: {
            status: :abort,
            message: NEGATIVE_REPLY
          }.to_json
        )
      end

      run_pipeline(message: message)
    rescue => e
      log_error("Chat failure", e)
      chat.add_message(
        role: :assistant,
        content: {
          status: :failure,
          message: "General failure encountered #{chat.id}",
          error: e.message
        }.to_json
      )
      chat.status_error!
      Sentry.capture_exception(e)
    rescue InterruptError
      # NOTE: a newer message was sent by the user
    end

    private

    def run_pipeline(message:)
      category = resolve_category(message)
      if category == :out_of_scope
        close_dispatch!
        return chat.add_message(role: :assistant, content: PromptBuilder::OUT_OF_SCOPE_REPLY)
      end

      # The read lane (:meta knowledge, :lookup live entity reads, :analytics
      # stats) is answered by DeskAgent in a single call. These are
      # conversational asides — they intentionally do NOT close an open write
      # dispatch, so staff can ask "how's today going?" mid-flow and resume.
      # Contrast with :out_of_scope, which terminates the dispatch entirely.
      return run_desk(message: message, category: category) if %i[meta lookup analytics].include?(category)

      confirm_gate  = ConfirmGate.evaluate(chat, message, previous_message)
      chat_dispatch = resolve_chat_dispatch(category)

      if dispatch_user_turns(chat_dispatch) >= MAX_DISPATCH_TURNS
        chat_dispatch.status_closed!
        return chat.add_message(role: :assistant, content: ITERATION_CAP_REPLY)
      end

      prior_status  = previous_dispatch_status(chat_dispatch)
      dispatch_resp = with_slow_response_warning { chat_dispatch.ask(message) }

      interrupt_on_updated_instructions!(chat_dispatch)
      return close_dispatch! if force_abort?

      parsed = ParsedDispatchResponse.from(dispatch_resp)

      route_dispatch(
        category: category,
        gate: confirm_gate,
        prior_status: prior_status,
        parsed: parsed,
        chat_dispatch: chat_dispatch
      )
    rescue Assistant::Embedder::Error => e
      log_error("Embedder failure", e)
      chat.add_message(
        role: :assistant,
        content: {
          status: :invalid,
          message: INVALID_ANSWER_REPLY
        }.to_json
      )
    end
    # rubocop:enable Metrics/MethodLength

    # rubocop:disable Metrics/MethodLength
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
        chat.add_message(
          role: :assistant,
          content: {
            status: :confirmation,
            message: parsed.confirmation_message,
            options: parsed.options
          }.to_json
        )

      when "unfulfilled"
        chat_dispatch&.update!(ai_session: {})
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

    def run_actor(category:, gate:, prior_status:, parsed:, chat_dispatch:)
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
        actor_chat.status_closed!
        chat_dispatch.status_closed!
        actor_resp = actor_chat.ask(parsed.prompt)

        raise_abort! if force_abort?

        chat.add_message(
          role: :assistant,
          content: {
            status: :done,
            message: actor_resp.content
          }.to_json
        )
      end
      Broadcaster.push
    rescue => e
      log_error("Actor failure", e)
      chat.add_message(
        role: :assistant,
        content: {
          status: :failure,
          message: "General failure encountered #{chat.id}",
          error: e.message,
          parsed: parsed
        }.to_json
      )
      Sentry.capture_exception(e)
    rescue AbortError
      chat_dispatch.status_closed!
    end
    # rubocop:enable Metrics/MethodLength

    def run_desk(message:, category:)
      desk = resolve_desk_chat
      response = desk.ask(message).content
      answer = response['message']
      desk.update!(
        ai_session: desk.ai_session.merge(
          "pending_followup" => answer.to_s.strip.end_with?("?") || response['status'] == 'confirmation',
          "last_category" => category.to_s
        )
      )
      chat.add_message(
        role: :assistant,
        content: response.to_json
      )
    rescue => e
      log_error("Desk failure", e)
      Sentry.capture_exception(e)
      chat.add_message(
        role: :assistant,
        content: {status: :done, message: DeskAgent::READ_FAILURE_REPLY}.to_json
      )
    end

    def resolve_desk_chat
      id = chat.children.status_open.where(agent: DeskAgent.name).ids.first
      id.present? ? DeskAgent.find(id) : DeskAgent.create_agent!(parent: chat)
    end

    # Skip the classifier on bare affirmatives or numbered option picks when a
    # dispatch is in progress — inherit the dispatch category so "yes" or "1"
    # continues the prior flow rather than being misclassified.
    #
    # The desk pending branch handles DeskAgent follow-up questions (e.g. the
    # agent ends with "Want me to break it down by day?"). A bare affirmative
    # routes back to the same DeskAgent child which has full conversation context.
    # Write dispatches always take precedence over desk pending.
    def resolve_category(message)
      if dispatch_open? && answered_confirmation?(message)
        dispatch_category || CategoryClassifier.classify(message)
      elsif desk_pending? && ConfirmGate.affirmative?(message)
        desk_last_category
      else
        CategoryClassifier.classify(message)
      end
    end

    def answered_confirmation?(message)
      ConfirmGate.affirmative?(message) \
        || ConfirmGate.option_pick?(message, previous_message)
    end

    # True when the DeskAgent's last response ended with an open question,
    # signalling it expects a follow-up from the user.
    def desk_pending?
      ai_session = chat.children.status_open.where(agent: DeskAgent.name).pick(:ai_session)
      ai_session.is_a?(Hash) && ai_session["pending_followup"] == true
    end

    def desk_last_category
      ai_session = chat.children.status_open.where(agent: DeskAgent.name).pick(:ai_session)
      return :analytics unless ai_session.is_a?(Hash) && ai_session["last_category"].present?

      ai_session["last_category"].to_sym
    end

    def dispatch_category
      ai_session = chat.children.status_open.where(agent: DispatchAgent.name).pick :ai_session
      return nil unless ai_session

      raw = ai_session["category"]
      raw.present? ? raw.to_sym : nil
    end

    def pending_dispatch_agent(category)
      id = chat.children.status_open.where(agent: DispatchAgent.name).ids.first
      DispatchAgent.find(id, category: category) if id.present?
    end

    def resolve_chat_dispatch(category)
      pending_dispatch_agent(category) || begin
        agent = DispatchAgent.create_agent!(parent: chat, category: category)
        agent.update!(ai_session: agent.ai_session.merge("category" => category.to_s))
        agent
      end
    end

    def dispatch_open?
      chat.children.status_open.exists?(agent: DispatchAgent.name)
    end

    def close_dispatch!
      chat.children.status_open.where(agent: DispatchAgent.name).find_each(&:status_closed!)
    end

    def force_abort!
      Rails.cache.write(chat.to_gid(abort: :orchestrator).to_param, Time.current.to_f, expires_in: 30.minutes)
    end

    def clear_abort!
      Rails.cache.delete(chat.to_gid(abort: :orchestrator).to_param)
    end

    def force_abort?
      return false unless Rails.cache.exist?(chat.to_gid(abort: :orchestrator).to_param)

      abort_at = Rails.cache.read(chat.to_gid(abort: :orchestrator).to_param)
      run_at <= abort_at
    end

    def raise_abort!
      raise AbortError, "aborted operation #{Time.current.to_f}"
    end

    def dispatch_user_turns(chat_dispatch)
      chat_dispatch.messages.where(role: "user").count
    end

    def previous_dispatch_status(chat_dispatch)
      msg = chat_dispatch.messages.where(role: "assistant").order(:created_at).last
      return nil unless msg

      # ruby_llm structured-output responses store the JSON Hash in content_raw;
      # msg.content can be blank in that case. Prefer content_raw when it's a Hash.
      payload = msg.content_raw.is_a?(Hash) ? msg.content_raw : msg.content
      parsed  = Assistant::ParsedDispatchResponse.from_content(payload)
      return nil unless %w[confirmation pending done].include?(parsed.status)

      parsed.status
    end

    def interrupt_on_updated_instructions!(chat_dispatch)
      message_created_at = chat_dispatch.messages.by(:user).maximum(:created_at)
      return unless run_at >= message_created_at.to_f

      raise InterruptError, "maximum message created #{message_created_at}"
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

    def with_slow_response_warning(threshold: SLOW_RESPONSE_THRESHOLD)
      task = Concurrent::ScheduledTask.execute(threshold) { chat_notify_slow_response }

      yield
    ensure
      task.cancel
    end

    def log_error(label, error)
      root      = Rails.root.to_s
      backtrace = Array(error.backtrace).select { |l| l.start_with?(root) }.first(10).join("\n    ")
      Rails.logger.tagged("Assistant::Orchestrator", "chat=#{chat.id}") do
        Rails.logger.error(<<~MSG.strip)
          #{label} — #{error.class}: #{error.message}
            #{backtrace}
        MSG
      end
    end

    def chat_notify_slow_response
      chat.add_message(
        role: :assistant,
        content: {
          status: :ephemeral,
          message: SLOW_RESPONSE_MESSAGE
        }.to_json
      )
    end

    def transaction(...)
      ActiveRecord::Base.transaction(...)
    end
  end
end
