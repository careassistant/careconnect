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

    INVALID_ANSWER_REPLY =
      "I couldn't make sense of that reply — could you rephrase or pick one of the options I showed?"

    SLOW_RESPONSE_THRESHOLD = 45
    SLOW_RESPONSE_MESSAGE   = "Still working on it, hang tight…"

    include Desk
    include Dispatch
    include Actor
    include FastPath

    AbortError     = Class.new(StandardError)
    InterruptError = Class.new(StandardError)

    option :chat
    option :previous_message, default: -> { chat.messages.by(:assistant).last }
    option :run_at, default: -> { Time.current.to_f }
    # Validated in-browser bi-encoder prediction (category + topic-shift). Defaults
    # to a null prediction so every read falls back to server-side classification.
    option :client_classification, default: -> { ClientClassification.from(nil) }

    def call(message:)
      chat.add_message(role: :user, content: message)

      if ConfirmGate.reset?(message)
        cancel_pending!
        chat.add_message(
          role: :assistant,
          content: {
            status: :abort,
            message: "Reset Chat #{chat.id}, closed."
          }.to_json
        )
        return chat.status_closed!
      end

      if ConfirmGate.negative?(message) && dispatch_awaiting?
        cancel_pending!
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
      # Deterministic structured commands (queue/start/finish) skip all three LLM
      # round-trips. On any non-match this returns false and the LLM pipeline runs.
      return if attempt_fast_path(message)

      # resolve_category may discard a stale session on topic shift, so snapshot
      # the awaiting status AFTER it (a cleared session must read as no prior status).
      category     = resolve_category(message)
      prior_status = chat.ai_session.is_a?(Hash) ? chat.ai_session["awaiting"] : nil

      if category == :out_of_scope
        close_dispatch!
        SessionStore.clear(chat)
        return chat.add_message(role: :assistant, content: PromptBuilder::OUT_OF_SCOPE_REPLY)
      end

      # The read lane (:meta knowledge, :lookup live entity reads, :analytics
      # stats) is answered by DeskAgent in a single call. These are
      # conversational asides — they intentionally do NOT close an open write
      # dispatch, so staff can ask "how's today going?" mid-flow and resume.
      # Contrast with :out_of_scope, which terminates the dispatch entirely.
      return run_desk(message: message, category: category) if desk_category?(category)

      confirm_gate  = ConfirmGate.evaluate(chat, message, previous_message)
      chat_dispatch = resolve_chat_dispatch(category)

      if dispatch_user_turns(chat_dispatch) >= MAX_DISPATCH_TURNS
        chat_dispatch.status_closed!
        SessionStore.clear(chat)
        return chat.add_message(role: :assistant, content: ITERATION_CAP_REPLY)
      end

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

    # Reuse the in-flight category when the user's message confirms / answers the
    # prior turn; otherwise classify a fresh goal. The "is this a confirmation"
    # test is deterministic (ConfirmGate regex + embeddings), branched per lane to
    # preserve prior behaviour:
    #   - desk lane (read): only an explicit affirmative continues a follow-up.
    #   - dispatch lane (write): an affirmative, an option pick, OR a free-form
    #     answer to a pending question continues the flow.
    #
    # When the message neither continues (!continuation?) nor stays on subject
    # (topic_shift? from the prior user turn), the user has moved on: discard the
    # pending session and close the open desk/dispatch children so the fresh
    # classification starts clean.
    def resolve_category(message)
      return session_category if awaiting? && session_category && continuation?(message)

      discard_stale_session! if awaiting? && topic_shifted?(message)
      classify_fresh(message)
    end

    # Trust a confident in-browser prediction (skipping the e5-large embed AND the
    # Mistral fallback); otherwise classify server-side exactly as before.
    def classify_fresh(message)
      trusted = client_classification.category
      return CategoryClassifier.classify(message) unless trusted

      logger.info("trusted client classification", category: trusted, chat_id: chat.id)
      trusted
    end

    # Bi-encoder DiscourseContinuity (user→user, no API): compares the prior USER
    # turn to the current message — both user-content, per its input contract. A
    # trusted in-browser topic-shift signal short-circuits the server embedding.
    def topic_shifted?(message)
      client_shift = client_classification.topic_shift
      return client_shift unless client_shift.nil?

      DiscourseContinuity.topic_shift?(previous_user_message, message)
    end

    # The user message before the current one (the current was appended at the
    # top of #call, so it is the last by(:user) row).
    def previous_user_message
      chat.messages.by(:user).order(:created_at, :id).last(2).first&.resolve_text.to_s
    end

    # Drop the pending session and close every open child (desk AND dispatch) so
    # the re-classified message builds fresh agents. The parent chat stays open.
    def discard_stale_session!
      SessionStore.clear(chat)
      chat.children.status_open.find_each(&:status_closed!)
    end

    def continuation?(message)
      return ConfirmGate.affirmative?(message) if desk_category?(session_category)

      dispatch_continuation?(message)
    end

    # Dispatch (write) lane: an explicit affirmative short-circuits (cheap +
    # Tagalog-aware), otherwise the cross-encoder ResponseGate decides
    # response-vs-shift against the pending prompt.
    def dispatch_continuation?(message)
      return true if ConfirmGate.affirmative?(message)

      responds_to_pending?(message)
    end

    def responds_to_pending?(message)
      ctx = PendingPromptContext.build(chat: chat, previous_message: previous_message, category: session_category)

      if ctx.options.present?
        DiscourseContinuity.response_to?(message, options: ctx.options)
      else
        DiscourseContinuity.response_to?(
          message,
          frame_anchor: ctx.frame_anchor,
          prior_user_message: ctx.prior_user_message,
          catalog: ctx.catalog,
          entities: ctx.entities
        )
      end
    end

    def awaiting?
      chat.ai_session.is_a?(Hash) && chat.ai_session["awaiting"].present?
    end

    def session_category
      return nil unless chat.ai_session.is_a?(Hash)

      raw = chat.ai_session["category"]
      raw.present? ? raw.to_sym : nil
    end

    # True only when there is a pending action in the WRITE (dispatch) lane — a
    # bare "no" cancels it; read-lane follow-ups are not cancelled this way.
    def dispatch_awaiting?
      awaiting? && !desk_category?(session_category)
    end

    def set_awaiting!(category, status)
      chat.update!(ai_session: {"category" => category.to_s, "awaiting" => status})
    end

    def cancel_pending!
      SessionStore.clear(chat)
      close_dispatch!
      force_abort!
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

    def interrupt_on_updated_instructions!(chat_dispatch)
      message_created_at = chat_dispatch.messages.by(:user).maximum(:created_at)
      return unless run_at >= message_created_at.to_f

      raise InterruptError, "maximum message created #{message_created_at}"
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
