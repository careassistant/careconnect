# frozen_string_literal: true

module Assistant
  # ReAct-style agent (Reason + Act) — POC.
  #
  # Unlike OrchestratorAgent / ActorAgent — where RubyLLM drives the tool
  # loop internally — this class owns the loop explicitly:
  #
  #   loop do
  #     step = think          # LLM emits Thought + (Action | Final Answer)
  #     break step.answer if step.final?
  #     observation = act(step)   # run the named tool
  #     scratchpad << [step, observation]
  #   end
  #
  # Each think call is a fresh single-turn structured-output request: the
  # reasoning trail lives in the scratchpad rendered into the prompt, not in
  # LLM-side conversation state.
  #
  # Currently wired to the customer CRUD surface only:
  #   find_customer / create_customer / update_customer.
  #
  # Usage:
  #   Assistant::ReactAgent.new(chat: chat).call(message: "update Bob's phone to +639171234567")
  class ReactAgent < ApplicationBase
    MODEL          = "mistral-large-latest"
    PROVIDER       = :mistral
    MAX_ITERATIONS = 8

    FINAL_ANSWER = "final_answer"

    ITERATION_CAP_REPLY = "I couldn't finish reasoning about this — could you rephrase?"
    PARSE_FAILURE_REPLY = "I lost my train of thought — could you restate the request?"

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

    option :chat
    option :max_iterations, default: -> { MAX_ITERATIONS }

    def call(message:)
      chat.add_message(role: :user, content: message)

      answer = react_loop(message)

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
      scratchpad = []

      max_iterations.times do
        step = think(message, scratchpad)
        return PARSE_FAILURE_REPLY if step.nil?
        return step.answer.presence || PARSE_FAILURE_REPLY if step.final?

        observation = act(step)
        logger.info("react step", action: step.action, observation: observation.inspect.truncate(200))
        scratchpad << [step, observation]
      end

      ITERATION_CAP_REPLY
    end

    # Reason: one structured-output LLM call producing the next Step.
    def think(message, scratchpad)
      response = RubyLLM
        .chat(model: MODEL, provider: PROVIDER, assume_model_exists: true)
        .with_instructions(system_prompt)
        .with_schema(StepSchema)
        .ask(user_prompt(message, scratchpad))

      parse_step(response.content)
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
    # Prompt assembly
    # ------------------------------------------------------------------

    def system_prompt
      <<~PROMPT
        You are a Care Connect staff assistant that solves requests step by step
        using the ReAct pattern: reason about what to do, act with ONE tool,
        observe the result, repeat. When you have everything you need, finish.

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
        - Look up a customer with find_customer BEFORE updating — update_customer
          needs the customer_code from a find result.
        - If a tool observation contains an `error` key, do not blindly retry the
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
    def tool_descriptions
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

    def user_prompt(message, scratchpad)
      return "Request: #{message}" if scratchpad.empty?

      <<~PROMPT
        Request: #{message}

        Steps so far:
        #{render_scratchpad(scratchpad)}
        Continue from the last observation. Produce the next step.
      PROMPT
    end

    # Replay of prior turns so the LLM sees its own reasoning trail.
    def render_scratchpad(scratchpad)
      scratchpad.map do |step, observation|
        <<~ENTRY
          Thought: #{step.thought}
          Action: #{step.action}
          Action Input: #{step.action_input.to_json}
          Observation: #{observation.to_json}
        ENTRY
      end.join("\n")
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
