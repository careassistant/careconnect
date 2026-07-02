# frozen_string_literal: true

module Assistant
  class ReactAgent
    # Deterministic write-confirmation gate — see docs/assistant/react-agent-feature.md §4.
    #
    # Untrusted writes pause for confirmation before the loop acts on them; the
    # next turn is resolved deterministically by ConfirmGate (never the LLM):
    # affirmative executes the stored step and resumes the loop, negative
    # cancels, anything else is treated as a fresh request.
    module Confirmation
      extend ActiveSupport::Concern

      AWAITING = "react_confirm"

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
        StepTurn.new(
          thought: data["thought"].to_s,
          action: data["action"].to_s,
          action_input: parse_action_input(data["action_input"]),
          answer: data["answer"].to_s
        )
      end
    end
  end
end
