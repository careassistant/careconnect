# frozen_string_literal: true

module Assistant
  class ReactAgent
    # Deterministic disambiguation guard — see docs/assistant/react-agent-feature.md §5.
    #
    # The prompt tells the LLM to stop and ask when find_customer returns fuzzy
    # matches, but small models blow through that rule. This guard enforces it
    # in code: intercept the customer write, build the ask ourselves, and let
    # the staff's answer through on the next turn.
    #
    # Shared instance state (owned here, read elsewhere):
    #   @session_start — set by the core `call` via #session_start?, read by
    #     #needs_disambiguation?.
    #   @skip_disambig_guard — set by #consume_disambig_flag!, read by
    #     StepChat#maybe_reset_step_chat! (a disambiguation-menu pick isn't a
    #     topic judgment).
    module DisambiguationGuard
      extend ActiveSupport::Concern

      # Requests where reusing even a SINGLE fuzzy find_customer match
      # silently is unsafe (the match may be a different person) — see
      # DispatchAgent's session-start rule 2.
      SESSION_START_REQUEST = /\b(walk[ -]?in|start)\b/i

      # Steps intercepted by the deterministic disambiguation guard.
      GUARDED_CUSTOMER_WRITES = %w[create_customer queue_customer start_queued_session].freeze
      DISAMBIG_MATCH_LIMIT    = 5
      DISAMBIG_KEY            = "react_disambig"

      def session_start?(message)
        SESSION_START_REQUEST.match?(message)
      end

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

        envelope(
          :confirmation,
          "I found existing customer(s) with that name — which one?\n\n#{lines.join("\n")}",
          options: options
        )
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
    end
  end
end
