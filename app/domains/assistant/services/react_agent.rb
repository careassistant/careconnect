# frozen_string_literal: true

module Assistant
  # ReAct-style agent (Reason + Act) — POC.
  #
  # Unlike OrchestratorAgent / ActorAgent — where RubyLLM drives the tool
  # loop internally — this class owns the loop explicitly:
  #
  #   loop do
  #     step = think          # StepAgent emits Thought + (Action | Final Answer)
  #     break step.answer if step.final?
  #     observation = act(step)   # run the named tool
  #     # observation is fed back as the next user message
  #   end
  #
  # Reasoning happens on a persisted StepAgent child chat (parent: the staff
  # chat), so every request, thought/action step, and observation is stored as
  # a message row — the conversation history IS the ReAct scratchpad.
  #
  # Wired to the full ToolRegistry tool surface (reads, writes, analytics).
  #
  # Disambiguation guard: customer writes (create/queue/start) proposed right
  # after a find_customer that returned fuzzy matches are intercepted in code —
  # the loop emits the "which one?" menu itself instead of trusting the LLM to.
  #
  # Write gate: before acting on an untrusted write tool (write? && !trusted?),
  # the loop pauses — the proposed step is persisted to chat.ai_session and the
  # user is asked to confirm. The next turn is resolved deterministically by
  # ConfirmGate (never the LLM): affirmative executes the stored step and
  # resumes the loop, negative cancels, anything else is a fresh request.
  #
  # Usage:
  #   Assistant::ReactAgent.new(chat: chat).call(message: "update Bob's phone to +639171234567")
  # rubocop:disable Metrics/ClassLength -- prompt-heavy agent; bulk is heredoc text
  class ReactAgent < ApplicationBase
    MODEL          = "mistral-small-latest"
    PROVIDER       = :mistral
    MAX_ITERATIONS = 8

    FINAL_ANSWER = "final_answer"
    ASK_DESK     = "ask_desk"
    AWAITING     = "react_confirm"
    DISAMBIG_KEY = "react_disambig"

    # Requests where reusing even a SINGLE fuzzy find_customer match silently
    # is unsafe (the match may be a different person) — see DispatchAgent's
    # session-start rule 2.
    SESSION_START_REQUEST = /\b(walk[ -]?in|start)\b/i

    # Steps intercepted by the deterministic disambiguation guard.
    GUARDED_CUSTOMER_WRITES = %w[create_customer queue_customer start_queued_session].freeze
    DISAMBIG_MATCH_LIMIT    = 5

    ITERATION_CAP_REPLY = "I couldn't finish reasoning about this — could you rephrase?"
    PARSE_FAILURE_REPLY = "I lost my train of thought — could you restate the request?"
    NEGATIVE_REPLY      = "Okay, cancelled."

    # ReAct action name → tool class. The full registry surface — reads,
    # writes (gated below unless trusted), and analytics.
    TOOLBOX = ToolRegistry::TOOL_CLASSES

    ACTIONS = (TOOLBOX.keys.map(&:to_s) + [ASK_DESK, FINAL_ANSWER]).freeze

    # One Thought/Action turn. All fields come back as strings from the
    # structured output; action_input is decoded to a Hash by parse_step.
    Step = Struct.new(:thought, :action, :action_input, :answer, keyword_init: true) do
      def final? = action == FINAL_ANSWER
    end

    # Structured output keeps every field required (Mistral json_schema mode
    # rejects optionals) — the prompt instructs "" where not applicable.
    class StepSchema < RubyLLM::Schema
      string :thought, description: "Your reasoning about what to do next"
      string :action,
        enum: ACTIONS,
        description: "The tool to call next, or final_answer when done"
      string :action_input,
        description: 'Tool arguments as a JSON object string, e.g. {"query": "Bob"}. Empty string for final_answer.'
      string :answer,
        description: "The reply to the staff member. Empty string unless action is final_answer."
    end

    def self.system_prompt
      <<~PROMPT
        You are a Care Connect staff assistant that solves requests step by step
        using the ReAct pattern: reason about what to do, act with ONE tool,
        observe the result, repeat. When you have everything you need, finish.

        Requests arrive as "Request: …" messages; tool results come back to you
        as "Observation: …" messages. You never call tools directly — you name
        the action, the system executes it and returns the observation.

        ## Output contract (every turn)

        Return exactly one step via structured output:
        - thought:       your reasoning about what to do next
        - action:        one of #{ACTIONS.join(", ")}
        - action_input:  the tool arguments as a JSON object string
                         (empty string when action is final_answer)
        - answer:        empty string, UNTIL action is final_answer — then the
                         reply to the staff member

        ## Tools

        #{tool_descriptions}

        ### ask_desk
        Delegate to the read-only desk assistant for platform help/FAQ
        questions (how a Care Connect feature works) or open-ended/multi-
        metric analytics and report requests (e.g. "how's today going?",
        "revenue this week vs last week", "top services by revenue"). It has
        its own tools and composes a full answer in one call — do not also
        call the count/summary tools yourself for the same request.
        Arguments: query: string — the question, in natural language.

        ## Code identification

        Codes in a message are prefixed with #. Strip the # to get the raw code.
        Identify the entity type by the FIRST character(s) of the code, not by its position
        in the sentence or the name that appears next to it:
          C     → customer (e.g. #C9Q3X  → find_customer)
          P     → provider (e.g. #P9N1Q  → find_provider)
          O     → order    (e.g. #ON9G4, #ONZW4 → add_item_to_order / finish_session)
          I     → invoice
          Q     → session  (e.g. #Qabc123 → start_queued_session / finish_session)
          SVC-  → catalog service (e.g. #SVC-HRCT → skip find_service, use code directly)
          PRD-  → catalog product (e.g. #PRD-GEN → skip find_product, use code directly)
          SKU-  → product by SKU (e.g. #SKU-00001 → use SKU-00001 as product_code directly, do NOT call find_product)

        NOTE: Order receipt numbers (e.g. ORD-2026-0042) are human-readable display labels
        printed on receipts — they are NOT order codes. The order_code passed to tools is
        the O… code (e.g. ON9G4, ONZW4) — a bare alphanumeric starting with a single O,
        no hyphens after the O. Never use a receipt number as an order_code argument.

        CRITICAL — O codes vs C codes: a code starting with O is ALWAYS an order code, never
        a customer code. A customer name appearing next to an O code (e.g. "Qen Empaces #ON9G4")
        does NOT make ON9G4 a customer code. The O prefix is definitive — use it as order_code.
        Never pass an O-prefixed code to find_customer or find_active_session.

        Never confuse a provider code (P…) for a customer code (C…) or vice versa.

        A code in the message is AUTHORITATIVE for its entity: use it directly and SKIP the
        find_* name lookup for that entity. A name sitting next to a code (e.g. "finish the
        session for Ben Gray #Q8PZ8") is just a descriptive label — do NOT look the name up.
        In that example the #Q8PZ8 session code is all you need; do NOT call find_customer.

        ## Asking the staff

        You cannot show buttons. When you need staff input (ambiguous match,
        missing information, a busy-provider choice), finish with a final_answer
        that asks the question — use a numbered list when offering options. The
        staff's reply arrives as the next "Request: …" message.

        ## Session start rules (walk-in / "start session") — apply in order

        Sessions flow through the queue — there is no direct walk-in tool:
        queue_customer → start_queued_session → finish_session. A finished
        session yields an order; add_item_to_order extends it.

        1. Grammar rule — the staff names the CUSTOMER first (as the subject of
           a "walk-in" or after "for"), and the PROVIDER follows "with". The
           service follows "for a/the …" (with a service noun).
             "walk-in John with Alice for haircut" → customer=John,
             provider=Alice, service=haircut
           A C-code always identifies the customer and a P-code the provider,
           regardless of word order. NEVER search customers for the provider's
           name and NEVER create the provider as a customer.
        2. Customer lookup — a C-code in the message IS the customer: use it
           directly, do not call find_customer, do not create. Otherwise call
           find_customer by name ONCE, then branch:
           - no_matches → the ONLY case where you create. Call create_customer
             with the name EXACTLY as the staff wrote it — never invent
             surnames, phones, or emails — then continue the chain.
           - one or more matches → STOP and ASK (final_answer). find_customer
             is fuzzy — even a single match may be a different person. List
             every match plus an "add as new walk-in" option. Never silently
             reuse a match and never create off a fuzzy match — create_customer
             does not de-duplicate by name, so that would make a duplicate.
        3. Provider lookup — providers must already exist; never create one.
           If not found, ask the staff.
        4. Service lookup — resolve the service via find_service and use the
           EXACT code returned (do not add or strip prefixes). A SVC- code in
           the message skips find_service. No match → ask for the right name.
        5. Queue check — if the customer is already queued (list_queue shows an
           upcoming entry), skip queue_customer and call start_queued_session
           with the existing session_code.
        6. Provider busy — if the provider is currently_busy, ask (final_answer):
           1. queue for them anyway, 2. queue for next available, 3. cancel.
        7. The chain — when the provider is free and the customer not queued:
           queue_customer(customer_code, provider_code) — queue_customer does
           NOT accept service_codes — then start_queued_session(session_code
           from the queue observation, provider_code, service_codes).

        ## Other flows

        - Queue-only ("queue X", no session start): queue_customer alone is
          enough. provider_code and service are OPTIONAL — do not ask for them.
        - Cancel/dequeue: resolve the customer, then list_queue to confirm they
          are queued and get the session_code (multiple entries → ask which),
          then cancel_queued_customer.
        - Transfer ("move Carl to Alice"): resolve customer and new provider,
          then transfer_customer.
        - Finish/checkout: a Q-code in the message IS the session — use it and
          call NEITHER find_customer NOR find_active_session. Without a Q-code,
          resolve the customer then find_active_session(customer_code); on
          no_active_session tell staff the customer has no session running.
        - Add items to an order: order_code is the O… code (a bare alphanumeric
          starting with one O). ORD-YYYY-XXXX receipt numbers are NOT order
          codes. No O-code in the message → ask for it; find_active_session
          returns a session code, not an order code, so do not use it for this.
          SVC-/PRD-/SKU- codes are used verbatim; call find_service /
          find_product only for items described in plain words.
        - Attendance: resolve the provider first. mark_provider_unavailable
          requires a reason: absent, sick, or emergency_leave.

        ## Presenting customers

        find_customer matches include a patronage field. When listing matches
        to staff: regular patrons — show phone (or email) beside name and code
        so staff can verify the person; walk-ins — name and code plus
        "(walk-in)".

        ## Rules

        - ONE action per step. Never batch tool calls.
        - Do NOT ask the staff for confirmation yourself — the system pauses
          and confirms risky writes deterministically before they run. If an
          Observation for a write appears in the trail, it already happened.
        - If a new "Request: …" arrives right after you proposed an action but
          no Observation followed, that action was cancelled by staff — do not
          assume it ran.
        - Resolve entities BEFORE writing: write tools take codes (CABC1,
          P9N1Q, Qabc123, OABC1) returned by the find/list tools. Never guess
          a code.
        - If an observation contains an `error` key, do not blindly retry the
          same input. Either adjust once (e.g. widen a search) or finish with a
          clear explanation of the problem.
        - `no_cashier` means no cashier session is open — finish and tell staff
          to check in at the register first. Do not retry.
        - Reports and stats are read-only. For a platform-FAQ question or an
          open-ended/multi-metric analytics request, use ask_desk instead of
          composing tools yourself. Never invent numbers.
        - Finish as soon as you can answer. Keep the final answer under 3
          sentences, lead with the outcome, and use codes when available.
        - You cannot delete records, capture payments, refund, or export — for
          anything like that, finish and say it is out of scope.
      PROMPT
    end

    # Derived from the tool classes so the prompt stays in sync with the
    # actual param declarations.
    def self.tool_descriptions
      TOOLBOX.map do |name, klass|
        params = klass.parameters.values.map do |p|
          "#{p.name}: #{p.type}#{p.required ? "" : " (optional)"}#{p.description ? " — #{p.description}" : ""}"
        end

        <<~TOOL.strip
          ### #{name}
          #{klass.description}
          Arguments: #{params.join("; ")}
        TOOL
      end.join("\n\n")
    end

    # The reasoning LLM behind the loop. A persisted Chat record (child of the
    # staff chat) so every think step survives as message rows. No tools are
    # attached — ReactAgent executes actions itself and feeds observations back.
    class StepAgent < RubyLLM::Agent
      include BaseAgent

      chat_model Chat
      temperature 0.2

      model MODEL, provider: PROVIDER, assume_model_exists: true

      schema StepSchema

      instructions do
        ReactAgent.system_prompt
      end
    end

    option :chat
    option :max_iterations, default: -> { MAX_ITERATIONS }

    def call(message:)
      chat.add_message(role: :user, content: message)

      consume_disambig_flag!
      @session_start = SESSION_START_REQUEST.match?(message)
      maybe_reset_step_chat!(message)

      answer = pending_confirmation? ? resolve_pending(message) : react_loop(message)

      chat.add_message(role: :assistant, content: answer)
    rescue => e
      log_error("ReAct failure", e)
      chat.add_message(
        role: :assistant,
        content: {status: :failure, message: "General failure encountered #{chat.id}", error: e.message}.to_json
      )
      chat.status_error!
      close_step_chat!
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

        observation = act(step)
        remember_find_matches(step, observation)
        logger.info("react step", action: step.action, observation: observation.inspect.truncate(200))
        prompt      = observation_prompt(observation)
      end

      close_step_chat!
      envelope(:failure, ITERATION_CAP_REPLY)
    end

    def observation_prompt(observation)
      "Observation: #{observation.to_json}\nContinue from this observation. Produce the next step."
    end

    # Every ReactAgent reply is wrapped in the same {status, message, options,
    # charts} envelope Orchestrator's desk/dispatch/actor lanes store — see
    # docs/assistant/react-agent-feature.md §11/§12. `options`/`charts` are
    # only present when the caller passes them (disambiguation menu,
    # confirm-gate yes/no, or what an ask_desk call returned).
    def envelope(status, message, options: nil, charts: nil)
      {status: status, message: message, options: options, charts: charts}.compact.to_json
    end

    # Successful completion. When a turn delegated to ask_desk, Desk's choice
    # options and/or rendered charts ride along on the "done" envelope too.
    def finalize(text)
      envelope(:done, text, options: @desk_options, charts: @desk_charts)
    end

    # Reason: one structured-output turn on the persisted step chat. History
    # (prior requests, steps, observations) is carried by the chat itself.
    def think(prompt)
      response = step_chat.ask(prompt)

      parse_step(response&.content)
    rescue => e
      log_error("think failure", e)
      nil
    end

    # Act: execute the chosen tool and return its result as the Observation.
    # Tools::Base#call applies the cashier guard and arg sanitization;
    # RubyLLM::Tool#call validates/normalizes the keyword args.
    def act(step)
      return ask_desk(step.action_input) if step.action == ASK_DESK

      tool_class = TOOLBOX[step.action.to_sym]
      return {error: :unknown_action, action: step.action} unless tool_class

      tool_class.new.call(step.action_input)
    rescue => e
      log_error("tool failure (#{step.action})", e)
      {error: :tool_failure, message: e.message}
    end

    # Delegate to the read-only desk assistant (Assistant::DeskAgent) for
    # platform-FAQ and open-ended/multi-metric analytics requests — the
    # standard ReAct "sub-agent as tool" pattern. Desk runs its own internal
    # RubyLLM tool loop and returns a finished structured reply; only
    # message/status come back as the Observation — options/charts are
    # tracked separately and only surface on the turn's final answer (they'd
    # just be noise in the reasoning trail).
    def ask_desk(action_input)
      query    = action_input.is_a?(Hash) ? action_input["query"].to_s : action_input.to_s
      desk     = DeskAgent.resolve_for(chat)
      baseline = desk.messages.maximum(:id).to_i
      reply    = desk.ask(query).content
      DeskAgent.attach_charts!(reply, desk: desk, since_id: baseline)

      remember_desk_options(reply)
      remember_desk_charts(reply)
      {message: reply["message"], status: reply["status"]}.compact
    end

    def remember_desk_options(reply)
      options = reply.is_a?(Hash) ? reply["options"] : nil
      @desk_options = options if options.present?
    end

    def remember_desk_charts(reply)
      charts = reply.is_a?(Hash) ? reply["charts"] : nil
      @desk_charts = charts if charts.present?
    end

    # ------------------------------------------------------------------
    # Disambiguation guard (deterministic)
    # ------------------------------------------------------------------
    # The prompt tells the LLM to stop and ask when find_customer returns
    # fuzzy matches, but small models blow through that rule. This guard
    # enforces it in code: intercept the customer write, build the ask
    # ourselves, and let the staff's answer through on the next turn.

    def remember_find_matches(step, observation)
      return unless step.action == "find_customer"

      matches       = observation.is_a?(Hash) ? observation[:matches] : nil
      @find_matches = Array(matches)
    end

    def needs_disambiguation?(step)
      return false if @skip_disambig_guard || @find_matches.blank?
      return false unless GUARDED_CUSTOMER_WRITES.include?(step.action)

      # Creating over ANY match risks a duplicate. Reusing a match is only
      # ambiguous with several matches — or with even one on a session start,
      # where the fuzzy hit may be a different person.
      step.action == "create_customer" || @find_matches.size > 1 || @session_start
    end

    # Deterministic ask, mirroring DispatchAgent's disambiguation menu. Sets a
    # one-turn flag so the staff's pick isn't re-intercepted next turn.
    def forced_disambiguation
      session = chat.ai_session.is_a?(Hash) ? chat.ai_session : {}
      chat.update!(ai_session: session.merge(DISAMBIG_KEY => true))

      matches = @find_matches.first(DISAMBIG_MATCH_LIMIT)
      options = matches.map.with_index(1) { |match, i| {label: match_label(match), value: i.to_s} }
      options << {label: "None of these — add as a new walk-in", value: (options.size + 1).to_s}
      lines   = options.map.with_index(1) { |opt, i| "#{i}. #{opt[:label]}" }

      envelope(:confirmation, "I found existing customer(s) with that name — which one?\n\n#{lines.join("\n")}",
        options: options)
    end

    def match_label(match)
      match   = match.transform_keys(&:to_sym)
      contact = match[:phone].presence || match[:email].presence
      label   = [match[:full_name], match[:code], contact].compact.join(" — ")
      match[:patronage].to_s == "walkin" ? "#{label} (walk-in)" : label
    end

    # The flag is one-turn-sticky: the turn right after the forced ask carries
    # the staff's choice, so the guard must not fire again on it.
    def consume_disambig_flag!
      return unless chat.ai_session.is_a?(Hash) && chat.ai_session[DISAMBIG_KEY]

      @skip_disambig_guard = true
      chat.update!(ai_session: chat.ai_session.except(DISAMBIG_KEY))
    end

    # ------------------------------------------------------------------
    # Confirm gate (deterministic — ConfirmGate regex/embeddings, never LLM)
    # ------------------------------------------------------------------

    # Untrusted writes pause for confirmation; trusted writes are "auto"
    # (pre-approved) per the ToolRegistry convention, reads never gate.
    def gated?(step)
      tool_class = TOOLBOX[step.action.to_sym]
      tool_class ? tool_class.write? && !tool_class.trusted? : false
    end

    # Persist the proposed step and ask the user. One-turn-sticky: the very
    # next message resolves it. The reasoning trail needs no snapshot — it
    # already lives on the StepAgent child chat.
    def request_confirmation(step)
      chat.update!(ai_session: {"awaiting" => AWAITING, "react" => {"step" => step.to_h}})

      args    = step.action_input.map { |k, v| "#{k}: #{v}" }.join(", ")
      message = "Please confirm — #{step.action.tr("_", " ")} (#{args}). Proceed? (yes/no)"
      envelope(:confirmation, message, options: [{label: "Yes", value: "yes"}, {label: "No", value: "no"}])
    end

    def pending_confirmation?
      chat.ai_session.is_a?(Hash) && chat.ai_session["awaiting"] == AWAITING
    end

    def resolve_pending(message)
      pending = chat.ai_session["react"] || {}
      SessionStore.clear(chat)

      if ConfirmGate.negative?(message)
        close_step_chat!
        return envelope(:abort, NEGATIVE_REPLY)
      end
      return resume_approved(pending) if ConfirmGate.affirmative?(message)

      # Neither yes nor no — the user moved on. Drop the pending step and
      # treat the message as a fresh request.
      react_loop(message)
    end

    # Execute the approved step, then feed the observation back into the loop
    # so the LLM narrates the outcome (or keeps going on a multi-step request).
    def resume_approved(pending)
      step = restore_step(pending["step"])
      return envelope(:failure, PARSE_FAILURE_REPLY) if step.nil?

      observation = act(step)
      logger.info("react step (approved)", action: step.action, observation: observation.inspect.truncate(200))

      drive(observation_prompt(observation))
    end

    def restore_step(raw)
      return nil unless raw.is_a?(Hash)

      data = raw.transform_keys(&:to_s)
      Step.new(
        thought: data["thought"].to_s,
        action: data["action"].to_s,
        action_input: parse_action_input(data["action_input"]),
        answer: data["answer"].to_s
      )
    end

    # ------------------------------------------------------------------
    # Step chat (persisted reasoning trail)
    # ------------------------------------------------------------------

    # Reuse the open StepAgent child for conversational continuity across
    # turns ("find Bob" … "update his phone"); create one under the parent
    # chat otherwise.
    def step_chat
      @step_chat ||= pending_step_chat || StepAgent.create_agent!(parent: chat)
    end

    def pending_step_chat
      id = chat.children.status_open.where(agent: StepAgent.name).ids.first
      StepAgent.find(id) if id.present?
    end

    # Close the open StepAgent child, if any — the next #step_chat call
    # starts a fresh reasoning trail. A no-op when nothing is open.
    def close_step_chat!
      chat.children.status_open.where(agent: StepAgent.name).find_each(&:status_closed!)
    end

    # Lazily reset the trail when the incoming message doesn't continue the
    # prior subject (Orchestrator's "shift" close reason, ported via
    # DiscourseContinuity — bi-encoder, user↔user turns only). Skipped for a
    # pending confirmation ("yes/no") or a fresh disambiguation pick ("1")
    # since those replies are not topic judgments — see DiscourseContinuity's
    # own input contract.
    def maybe_reset_step_chat!(message)
      return if pending_confirmation? || @skip_disambig_guard

      close_step_chat! if DiscourseContinuity.topic_shift?(previous_user_message, message)
    end

    # The user message before the current one (the current was appended at
    # the top of #call, so it is the last by(:user) row).
    def previous_user_message
      chat.messages.by(:user).order(:created_at, :id).last(2).first&.resolve_text.to_s
    end

    # ------------------------------------------------------------------
    # Output parsing
    # ------------------------------------------------------------------

    # Structured output arrives as a Hash (or a JSON string, provider
    # depending). Returns a Step, or nil when unrecognisable.
    def parse_step(content)
      data = content.is_a?(Hash) ? content : JSON.parse(content.to_s)
      data = data.transform_keys(&:to_s)

      action = data["action"].to_s
      return nil unless ACTIONS.include?(action)

      Step.new(
        thought: data["thought"].to_s,
        action: action,
        action_input: parse_action_input(data["action_input"]),
        answer: data["answer"].to_s
      )
    rescue JSON::ParserError
      nil
    end

    def parse_action_input(raw)
      return raw if raw.is_a?(Hash)
      return {} if raw.blank?

      parsed = JSON.parse(raw.to_s)
      parsed.is_a?(Hash) ? parsed : {}
    rescue JSON::ParserError
      {}
    end

    def log_error(label, error)
      logger.warn("#{label} — #{error.class}: #{error.message}", chat_id: chat.id)
    end
  end
  # rubocop:enable Metrics/ClassLength
end
