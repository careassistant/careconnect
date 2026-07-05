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

      # Detects a phone number or email embedded anywhere in the message
      # (not anchored to the whole string — "his phone number is 0917..." /
      # "with phone number 0917..." must match, not just a bare "0917...").
      # Unanchored, so it's a loose "looks like contact info" check, not
      # validation.
      EMAIL_LIKE = /[\w.+-]+@[\w-]+\.[\w.-]+/

      # Reuse the open StepAgent child for conversational continuity across
      # turns ("find Bob" … "update his phone"); create one under the parent
      # chat otherwise.
      def step_chat
        @step_chat ||= pending_step_chat || step_agent_class.create_agent!(parent: chat)
      end

      def pending_step_chat
        id = chat.children.status_open.where(agent: step_agent_class.name).ids.first
        step_agent_class.find(id) if id.present?
      end

      # Close the open StepAgent child, if any — the next #step_chat call
      # starts a fresh reasoning trail. A no-op when nothing is open.
      def close_step_chat!
        chat.children.status_open.where(agent: step_agent_class.name).find_each(&:status_closed!)
      end

      def step_agent_class
        self.class.step_agent
      end

      # Lazily reset the trail when the incoming message doesn't continue the
      # prior subject (Orchestrator's "shift" close reason, ported via
      # DiscourseContinuity — bi-encoder, user↔user turns only). Skipped for a
      # pending confirmation ("yes/no") or a fresh disambiguation pick ("1")
      # since those replies are not topic judgments — see DiscourseContinuity's
      # own input contract. Also skipped when the message looks like it's
      # answering the assistant's own last reply (#continues_pending_reply?),
      # checked first — see that method's comment for why.
      def maybe_reset_step_chat!(message)
        return if pending_confirmation? || @skip_disambig_guard
        return if continues_pending_reply?(message)

        close_step_chat! if DiscourseContinuity.topic_shift?(previous_user_message, message)
      end

      # Checked BEFORE topic_shift? — mirrors Orchestrator's own two-tier
      # continuation?/topic_shifted? check (resolve_category). The bi-encoder
      # topic_shift? alone misclassifies short, context-free follow-ups (a
      # bare phone number after "add customer henry bane" scores as an
      # unrelated topic shift — verified live) because it has no lexical/
      # semantic overlap with the prior turn.
      #
      # Verified this does NOT fully fix it either: DiscourseContinuity's own
      # cross-encoder reranker ranks the phone number correctly *above* the
      # "unrelated" sentinel (0.0553 vs 0.0318) but falls just under
      # ResponseGate::MARGIN (0.03, gap 0.0235) — a near-miss, not a
      # categorical failure. This exact case
      # (docs/assistant/answer_vs_shift_investigation.md §1: "What is the
      # customer phone number? / 0917 555 1234") was flagged as hard early in
      # that investigation and never re-validated against the final
      # dual-anchor recipe (§8b), which solved a *different* hard-case class
      # (anaphora, new-item continuations) — this one slipped through.
      #
      # #bare_data_reply? is a deterministic pre-gate for exactly this shape
      # of miss, matching the investigation's own recommended mitigation for
      # referentially-dependent replies (§8a #3, "ellipsis = continuation
      # cue... cheap regex, no coref needed"): a phone number or email has NO
      # lexical content for any encoder model to rank in the first place, so
      # don't ask one — bias toward continuation, the safe direction (worst
      # case the trail carries a little extra unrelated history; the other
      # direction silently loses all context for who the reply was even for).
      def continues_pending_reply?(message)
        return true if bare_data_reply?(message)

        options = previous_assistant_options
        return DiscourseContinuity.response_to?(message, options: options) if options.present?

        DiscourseContinuity.response_to?(message, prior_user_message: previous_user_message)
      end

      # A phone number (7+ digits once non-digits are stripped) or an email
      # address, anywhere in the message.
      def bare_data_reply?(message)
        text = message.to_s
        text.gsub(/\D/, "").length >= 7 || text.match?(EMAIL_LIKE)
      end

      # {label, value} pairs from the last assistant reply's envelope, if it
      # was a bounded prompt (confirm-gate yes/no, disambiguation menu) — same
      # source Message#options already reads for the frontend.
      def previous_assistant_options
        Array(chat.messages.by(:assistant).order(:created_at, :id).last&.options)
          .filter_map { |opt| (opt["label"] || opt[:label]).presence }
      end

      # The user message before the current one (the current was appended at
      # the top of #call, so it is the last by(:user) row).
      def previous_user_message
        chat.messages.by(:user).order(:created_at, :id).last(2).first&.resolve_text.to_s
      end
    end
  end
end
