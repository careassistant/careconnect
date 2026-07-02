# frozen_string_literal: true

module Assistant
  class ReactAgent
    # Lifecycle of the persisted StepAgent child chat — see
    # docs/assistant/react-agent-feature.md §2.2 and §9.1.
    #
    # The child is reused across turns for conversational continuity ("find
    # Bob" … "update his phone"), and closed at the points documented in §9.1
    # (iteration cap, negative confirmation, unhandled error — all in the core
    # class) plus lazily here whenever the incoming message doesn't continue
    # the prior subject.
    #
    # Shared instance state (read here, owned elsewhere):
    #   @skip_disambig_guard — set by DisambiguationGuard#consume_disambig_flag!;
    #     a disambiguation-menu pick ("1") isn't a topic judgment, so the
    #     topic-shift check is skipped right after one.
    module StepChat
      extend ActiveSupport::Concern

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
    end
  end
end
