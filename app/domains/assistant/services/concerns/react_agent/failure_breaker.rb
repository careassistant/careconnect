# frozen_string_literal: true

module Assistant
  class ReactAgent
    # Repeated-failure breaker — see docs/assistant/react-agent-feature.md §9.2.
    #
    # Small models retry an identical failing tool call until the iteration
    # cap and surface the generic ITERATION_CAP_REPLY, hiding the actual
    # error from staff. This concern tracks failure signatures across the
    # loop's iterations (loop-local instance state — no ai_session writes)
    # and, once the SAME action+input has failed REPEAT_FAILURE_LIMIT times,
    # breaks the loop with one forced-finish LLM call that narrates the
    # error — falling back to a deterministic failure envelope if that call
    # itself doesn't produce a final answer.
    module FailureBreaker
      extend ActiveSupport::Concern

      FORCED_FINISH_SUFFIX = <<~PROMPT
        This exact action has now failed twice with the same error. Do NOT retry it.
        Produce final_answer explaining the problem to the staff member.
      PROMPT

      def record_step_failure(step, observation)
        return unless observation.is_a?(Hash) && observation.key?(:error)

        entry = step_failures[failure_signature(step)] ||= {count: 0, observation: nil}

        entry[:count] += 1

        entry[:observation] = observation
      end

      def repeated_failure?(step)
        entry = step_failures[failure_signature(step)]
        entry.present? && entry[:count] >= REPEAT_FAILURE_LIMIT
      end

      # One last LLM call to narrate the repeated error; deterministic
      # fallback (and step-chat close, matching the iteration-cap exit) when
      # that call doesn't come back as a parseable final answer.
      def break_repeated_failure(step)
        observation = step_failures[failure_signature(step)][:observation]
        final       = think("Observation: #{observation.to_json}\n#{FORCED_FINISH_SUFFIX}")
        return finalize(final.answer) if final&.final? && final.answer.present?

        close_step_chat!
        envelope(:failure, fallback_failure_message(step, observation))
      end

      def failure_signature(step)
        [step.action, step.action_input]
      end

      def step_failures
        @step_failures ||= {}
      end

      def fallback_failure_message(step, observation)
        detail = observation[:message].presence || observation[:error].to_s.tr("_", " ")
        "I couldn't complete #{step.action.tr("_", " ")} — #{detail}."
      end
    end
  end
end
