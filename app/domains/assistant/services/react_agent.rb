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
  # Currently wired to the customer CRUD surface only:
  #   find_customer / create_customer / update_customer.
  #
  # Write gate: before acting on an untrusted write tool (write? && !trusted?),
  # the loop pauses — the proposed step is persisted to chat.ai_session and the
  # user is asked to confirm. The next turn is resolved deterministically by
  # ConfirmGate (never the LLM): affirmative executes the stored step and
  # resumes the loop, negative cancels, anything else is a fresh request.
  #
  # Usage:
  #   Assistant::ReactAgent.new(chat: chat).call(message: "update Bob's phone to +639171234567")
  class ReactAgent < ApplicationBase
    MODEL          = "mistral-large-latest"
    PROVIDER       = :mistral
    MAX_ITERATIONS = 8

    FINAL_ANSWER = "final_answer"
    AWAITING     = "react_confirm"

    ITERATION_CAP_REPLY = "I couldn't finish reasoning about this — could you rephrase?"
    PARSE_FAILURE_REPLY = "I lost my train of thought — could you restate the request?"
    NEGATIVE_REPLY      = "Okay, cancelled."

    # ReAct action name → tool class. Only the customer CRUD interface for now.
    TOOLBOX = {
      find_customer:   Tools::FindCustomer,
      create_customer: Tools::CreateCustomer,
      update_customer: Tools::UpdateCustomer
    }.freeze

    ACTIONS = (TOOLBOX.keys.map(&:to_s) + [FINAL_ANSWER]).freeze

    # One Thought/Action turn. All fields come back as strings from the
    # structured output; action_input is decoded to a Hash by parse_step.
    Step = Struct.new(:thought, :action, :action_input, :answer, keyword_init: true) do
      def final? = action == FINAL_ANSWER
    end

    # Structured output keeps every field required (Mistral json_schema mode
    # rejects optionals) — the prompt instructs "" where not applicable.
    class StepSchema < RubyLLM::Schema
      string :thought, description: "Your reasoning about what to do next"
      string :action, enum: ACTIONS,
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

        ## Rules

        - ONE action per step. Never batch tool calls.
        - Do NOT ask the staff for confirmation yourself — the system pauses
          and confirms risky writes deterministically before they run. If an
          Observation for a write appears in the trail, it already happened.
        - If a new "Request: …" arrives right after you proposed an action but
          no Observation followed, that action was cancelled by staff — do not
          assume it ran.
        - Look up a customer with find_customer BEFORE updating — update_customer
          needs the customer_code from a find result.
        - If an observation contains an `error` key, do not blindly retry the
          same input. Either adjust once (e.g. widen a search) or finish with a
          clear explanation of the problem.
        - When creating a customer that may already exist, find first; if a match
          with the same phone exists, finish and tell staff instead of creating.
        - Finish as soon as you can answer. Keep the final answer under 3
          sentences, lead with the outcome, and use codes (CABC1) when available.
        - You cannot delete customers or handle anything beyond customer
          create / lookup / update — for anything else, finish and say it is
          out of scope.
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

      answer = pending_confirmation? ? resolve_pending(message) : react_loop(message)

      chat.add_message(role: :assistant, content: answer)
    rescue => e
      log_error("ReAct failure", e)
      chat.add_message(
        role: :assistant,
        content: {status: :failure, message: "General failure encountered #{chat.id}", error: e.message}.to_json
      )
      chat.status_error!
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
        return PARSE_FAILURE_REPLY if step.nil?
        return step.answer.presence || PARSE_FAILURE_REPLY if step.final?
        return request_confirmation(step) if gated?(step)

        observation = act(step)
        logger.info("react step", action: step.action, observation: observation.inspect.truncate(200))
        prompt = observation_prompt(observation)
      end

      ITERATION_CAP_REPLY
    end

    def observation_prompt(observation)
      "Observation: #{observation.to_json}\nContinue from this observation. Produce the next step."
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
      tool_class = TOOLBOX[step.action.to_sym]
      return {error: :unknown_action, action: step.action} unless tool_class

      tool_class.new.call(step.action_input)
    rescue => e
      log_error("tool failure (#{step.action})", e)
      {error: :tool_failure, message: e.message}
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

      args = step.action_input.map { |k, v| "#{k}: #{v}" }.join(", ")
      "Please confirm — #{step.action.tr("_", " ")} (#{args}). Proceed? (yes/no)"
    end

    def pending_confirmation?
      chat.ai_session.is_a?(Hash) && chat.ai_session["awaiting"] == AWAITING
    end

    def resolve_pending(message)
      pending = chat.ai_session["react"] || {}
      SessionStore.clear(chat)

      return NEGATIVE_REPLY if ConfirmGate.negative?(message)
      return resume_approved(pending) if ConfirmGate.affirmative?(message)

      # Neither yes nor no — the user moved on. Drop the pending step and
      # treat the message as a fresh request.
      react_loop(message)
    end

    # Execute the approved step, then feed the observation back into the loop
    # so the LLM narrates the outcome (or keeps going on a multi-step request).
    def resume_approved(pending)
      step = restore_step(pending["step"])
      return PARSE_FAILURE_REPLY if step.nil?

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
end
