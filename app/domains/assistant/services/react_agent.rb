# frozen_string_literal: true

module Assistant
  # ReAct-style agent (Reason + Act) — POC.
  #
  # Unlike OrchestratorAgent / ActorAgent — where RubyLLM drives the tool
  # loop internally — this class owns the loop explicitly:
  #
  #   loop do
  #     step = think(prompt)      # StepAgent emits Thought + (Action | Final Answer)
  #     break step.answer if step.final?
  #     observation = act(step)   # run the named tool
  #     # observation is fed back as the next user message
  #   end
  #
  # This file holds only the driving loop (call/react_loop/drive/act/think)
  # and the shared reply envelope. Everything else lives in a dedicated file,
  # same pattern as Assistant::Orchestrator + its concerns/orchestrator/*:
  #
  #   react_agent/step_turn.rb                      StepTurn — a PORO that
  #                                                 parses itself from raw
  #                                                 data (.from, one
  #                                                 Thought/Action turn)
  #   react_agent/step_schema.rb                    StepSchema (the
  #                                                 structured-output shape)
  #   react_agent/step_agent.rb                     StepAgent < RubyLLM::Agent
  #                                                 — pure RubyLLM::Agent
  #                                                 configuration (model,
  #                                                 schema, instructions); no
  #                                                 custom methods (see note
  #                                                 on #think below)
  #   react_agent/prompt.rb                         the system prompt text
  #   concerns/react_agent/disambiguation_guard.rb  §5 — deterministic "which
  #                                                 one?" interception
  #   concerns/react_agent/confirmation.rb          §4 — deterministic write
  #                                                 confirmation gate
  #   react_agent/delegates/*.rb                    §11 — delegate registry
  #                                                 entries (Desk, …)
  #   concerns/react_agent/delegation.rb            §11 — DELEGATES routing
  #   concerns/react_agent/step_chat.rb             §2.2/§9.1 — StepAgent child
  #                                                 chat lifecycle
  #
  # See docs/assistant/react-agent-feature.md for the full design writeup —
  # each section above is cross-referenced to where its behavior now lives.
  #
  # Usage:
  #   Assistant::ReactAgent.new(chat: chat).call(message: "update Bob's phone to +639171234567")
  class ReactAgent < ApplicationBase
    include DisambiguationGuard
    include Confirmation
    include Delegation
    include StepChat
    include Interrupt
    include FailureBreaker
    MODEL                = "mistral-small-latest"
    PROVIDER             = :mistral
    MAX_ITERATIONS       = 8
    # Identical action+input failures tolerated before the loop stops
    # retrying and force-finalizes — see FailureBreaker.
    REPEAT_FAILURE_LIMIT = 2
    # Hard recursion ceiling — the root agent runs at depth 0, its
    # delegates at depth 1, theirs at depth 2. At MAX_DEPTH delegation is
    # refused (see Delegation) so a delegate answers with its own tools.
    MAX_DEPTH            = 2

    FINAL_ANSWER = "final_answer"

    ITERATION_CAP_REPLY = "I couldn't finish reasoning about this — could you rephrase?"
    PARSE_FAILURE_REPLY = "I lost my train of thought — could you restate the request?"
    NEGATIVE_REPLY      = "Okay, cancelled."

    # ReAct action name → tool class. The full registry surface — reads,
    # writes (gated below unless trusted), and analytics.
    TOOLBOX = ToolRegistry::TOOL_CLASSES

    # Delegation registry — sub-agents the loop can hand a step to. Two
    # kinds of entry: Delegates::Base subclasses (self-contained, e.g.
    # Desk) and ReactAgent subclasses (recursive agent delegates).
    # Adding an agent = one class + one entry here.
    #
    # Values are class-name STRINGS, constantized lazily by `.delegates`
    # below — never bare class references. A recursive delegate's `class
    # Foo < ReactAgent` needs ReactAgent already resolved, but a bare
    # class reference here needs Foo already resolved; whichever file
    # Zeitwerk (or a spec) touches first raises NameError resolving the
    # other mid-require (Ruby's require guard won't re-enter a file
    # that's already loading, so the constant it would have defined
    # never appears in time).
    # Storing a string and resolving it at call time — long after every
    # file has finished loading — breaks the cycle for every future
    # delegate, not just this one.
    DELEGATES = {
      ask_desk: "Assistant::ReactAgent::Delegates::Desk",
      ask_booking: "Assistant::BookingAgent"
    }.freeze

    # Subclass configuration surface — a recursive agent delegate is a
    # ReactAgent subclass overriding these (plus its own StepAgent subclass
    # for instructions/model/schema). Root defaults return the constants
    # above, so root behavior is unchanged.
    class << self
      def toolbox = TOOLBOX

      # Constantizes each registry value (see DELEGATES comment above).
      # Accepts an already-resolved class too (specs stub_const DELEGATES
      # with real classes for convenience) so either form works. Derived,
      # deliberately not memoized: specs swap DELEGATES with stub_const,
      # and a cached hash would leak across examples.
      def delegates
        DELEGATES.transform_values { |value| value.is_a?(String) ? value.constantize : value }.freeze
      end

      def step_agent = StepAgent
      def description = self::DESCRIPTION
      # Recursive agent delegates don't (yet) carry a worked example of
      # their own — nil-safe, same pattern as Delegates::Base#elicitation,
      # so Prompt.delegate_elicitations can iterate DELEGATES regardless of
      # which of the two entry kinds (see comment above) it hits.
      def elicitation = nil

      # Derived (deliberately not memoized: specs swap DELEGATES with
      # stub_const, and a cached list would leak across examples).
      def actions
        (toolbox.keys.map(&:to_s) + delegates.keys.map(&:to_s) + [FINAL_ANSWER]).freeze
      end
    end

    option :chat
    option :max_iterations, default: -> { MAX_ITERATIONS }
    option :depth, default: -> { 0 }
    option :root_chat, default: -> { chat }

    def call(message:)
      chat.add_message(role: :user, content: message)

      if ConfirmGate.reset?(message)
        cancel_pending!
        chat.add_message(role: :assistant, content: envelope(:abort, "Reset Chat #{chat.id}, closed."))
        return chat.status_closed!
      end

      consume_disambig_flag!
      @session_start = session_start?(message)

      # WARN: topic_shift? check here, if true, it will close the current step_chat
      maybe_reset_step_chat!(message)

      answer = pending_confirmation? ? resolve_pending(message) : react_loop(message)

      chat.add_message(role: :assistant, content: answer)
    rescue AbortError
      # A newer message superseded this turn (see Interrupt) — silent,
      # step chat will be closed if there was a topic shift
    rescue => e
      log_error("ReAct failure", e)
      chat.add_message(
        role: :assistant,
        content: {status: :failure, message: "General failure encountered #{chat.id}", error: e.message}.to_json
      )
      chat.status_error!
      close_step_chat!
    end

    # Nested entry point — the parent loop is the "user" (see Delegation).
    # Same turn skeleton as #call minus the root-only concerns (reset
    # handling, discourse continuity, session-start detection stays because
    # the disambiguation guard needs it), and the reply envelope comes back
    # to the caller as a parsed Hash. Raises AbortError through to the
    # parent's own rescue — an abort must stop the whole tree.
    def delegate_call(message)
      chat.add_message(role: :user, content: message)
      consume_disambig_flag!
      @session_start = session_start?(message)

      answer = pending_confirmation? ? resolve_pending(message) : react_loop(message)

      chat.add_message(role: :assistant, content: answer)
      JSON.parse(answer)
    end

    private

    # ------------------------------------------------------------------
    # The loop
    # ------------------------------------------------------------------

    def react_loop(message)
      drive("Request: #{message}")
    end

    def drive(prompt)
      max_iterations.times do
        step = think(prompt)
        return envelope(:failure, PARSE_FAILURE_REPLY) if step.nil?
        return finalize(step.answer.presence || PARSE_FAILURE_REPLY) if step.final?
        return forced_disambiguation if needs_disambiguation?(step)
        return request_confirmation(step) if gated?(step)
        return break_repeated_failure(step) if repeated_failure?(step)

        raise_abort! if force_abort?

        observation = act(step)
        if delegate?(step) && delegate_confirmation?(observation)
          return bubble_delegate_confirmation(
            step.action,
            observation
          )
        end

        record_step_failure(step, observation)
        remember_find_matches(step, observation)
        logger.info("react_step", action: step.action, observation: observation.inspect.truncate(200))

        prompt = observation_prompt(observation)
      end

      close_step_chat!
      envelope(:failure, ITERATION_CAP_REPLY)
    end

    # Reason: one structured-output turn on the persisted step chat. History
    # (prior requests, steps, observations) is carried by the chat itself.
    #
    # Lives here rather than on StepAgent: `step_chat.ask(prompt)` is safe
    # because `#ask` is delegated straight through by RubyLLM::Agent onto the
    # underlying Assistant::Chat record — but `StepAgent.find`/`.create_agent!`
    # (see StepChat) return that Chat record itself, not a StepAgent-typed
    # object (RubyLLM::Agent subclasses are class-level configuration holders
    # only — verified live: `step_chat.class` is `Assistant::Chat`,
    # `.is_a?(StepAgent)` is false). Any *custom* instance method defined on
    # StepAgent would be unreachable through what #step_chat actually returns.
    def think(prompt)
      response = step_chat.ask(prompt)

      StepTurn.from(response&.content, actions: self.class.actions)
    rescue => e
      log_error("think failure", e)
      nil
    end

    def observation_prompt(observation)
      "Observation: #{observation.to_json}\nContinue from this observation. Produce the next step."
    end

    # Every ReactAgent reply is wrapped in the same {status, message, ...}
    # envelope Orchestrator's desk/dispatch/actor lanes store — see
    # docs/assistant/react-agent-feature.md §11/§12. Extra fields (e.g.
    # `options`, `charts`) are only present when the caller passes them
    # (disambiguation menu, confirm-gate yes/no, or opaque passback data a
    # delegate call returned — see Delegation).
    def envelope(status, message, **fields)
      {status: status, message: message, **fields}.compact.to_json
    end

    # Successful completion. Any opaque passback data a delegated call
    # accumulated on @delegate_extras (see Delegation) rides along on the
    # "done" envelope too.
    def finalize(text)
      envelope(:done, text, **(@delegate_extras || {}))
    end

    # Act: execute the chosen tool and return its result as the Observation.
    # Tools::Base#call applies the cashier guard and arg sanitization;
    # RubyLLM::Tool#call validates/normalizes the keyword args.
    def act(step)
      return delegate(step) if delegate?(step)

      tool_class = self.class.toolbox[step.action.to_sym]
      return {error: :unknown_action, action: step.action} unless tool_class

      # Wrapped in a transaction so a write superseded by a newer message
      # (force_abort?, checked right after the write) rolls back cleanly —
      # see Interrupt. AbortError must NOT fall into the generic rescue
      # below: that would turn it into an ordinary {error: :tool_failure}
      # observation fed back to the LLM, and the loop would keep reasoning
      # instead of actually stopping.
      # requires_new: true forces a real SAVEPOINT rather than joining
      # whatever transaction is already open — without it, a nested
      # `transaction do...end` is a no-op wrapper in Rails, and raising
      # inside it wouldn't roll back until the outermost transaction
      # unwinds (which, under a test's DatabaseCleaner-wrapped transaction,
      # is only at test teardown — the write would incorrectly appear to
      # persist for the rest of that example).
      transaction(requires_new: true) do
        result = tool_class.new.call(step.action_input)
        raise_abort! if force_abort?
        result
      end
    rescue AbortError
      raise
    rescue => e
      log_error("tool failure (#{step.action})", e)
      {error: :tool_failure, message: e.message}
    end

    def log_error(label, error)
      logger.warn("#{label} — #{error.class}: #{error.message}", chat_id: chat.id)
    end

    # Mirrors Orchestrator#cancel_pending! — drop any pending state and mark
    # abort so a still-running turn for this chat (see Interrupt) gets
    # interrupted too. `close_step_chat!` here is mostly redundant with
    # `chat.status_closed!`'s own `after_commit :close_children_chats`
    # cascade in the reset path below, but kept for parity with
    # Orchestrator's own `cancel_pending!` and in case this is ever reused
    # from a path that doesn't close the whole chat.
    def cancel_pending!
      SessionStore.clear(chat)
      close_step_chat!
      force_abort!
    end
  end
end
