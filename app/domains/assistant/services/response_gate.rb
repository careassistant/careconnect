# frozen_string_literal: true

module Assistant
  # Decides whether a user reply is a RESPONSE to the assistant's prompt or a
  # TOPIC SHIFT away from it — locally, no LLM/API.
  #
  # Mechanism (Assistant::Reranker cross-encoder): rank the reply against the
  # prompt's context documents plus a fixed "different/unrelated" SENTINEL. A
  # reply that ranks a context doc above the sentinel by a MARGIN is a response;
  # if the sentinel wins (or the lead is below MARGIN) it's a topic shift.
  # Topic shifts reliably pin to the sentinel (lead ~0), which is the robust side.
  #
  # Two prompt shapes — see docs/assistant/answer_vs_shift_investigation.md §4b/§8:
  #   - bounded   (options present) -> rank vs numbered option labels
  #   - open-ended (no options)     -> rank vs [frame anchor, prior user message],
  #                                    with a catalog pre-gate + pronoun resolution
  #                                    to recover new-item and anaphoric continuations
  #
  # Safe-defaults to "response" on reranker failure so a transient error never
  # silently drops the user's in-flight prompt. The caller supplies the runtime
  # state (option labels, frame anchor, prior user message, catalog, pronoun map);
  # this service owns only the decision logic.
  module ResponseGate
    module_function

    SENTINEL = "a different or unrelated task"
    MARGIN   = 0.03
    PRONOUNS = /\b(her|him|them|it)\b/i

    # Bounded prompt: did `reply` pick one of `option_labels` (vs shift away)?
    # `option_labels` are the human labels, e.g. ["Alice", "Bob"] or ["yes", "no"].
    def response_to_options?(reply, option_labels)
      labels = Array(option_labels).each_with_index.map { |label, i| "#{i + 1}. #{label}" }
      picks_context?(reply, labels)
    end

    # Open-ended prompt: did `reply` continue the active task (vs shift away)?
    #   frame_anchor       - abstract descriptor of the active frame,
    #                        e.g. "Maria order: add or change services and products"
    #   prior_user_message - the user's previous turn (the task subject)
    #   catalog            - known service/product terms; a hit => continuation
    #   entities           - pronoun => referent map, e.g. {"her" => "Maria"}
    def response_to_prompt?(reply, frame_anchor:, prior_user_message:, catalog: [], entities: {})
      return false if reply.to_s.strip.empty?
      return true if catalog_hit?(reply, catalog)

      anchors = [frame_anchor, prior_user_message].compact.map(&:to_s).reject(&:empty?)
      picks_context?(resolve_pronouns(reply, entities), anchors)
    end

    # --- private ---

    def picks_context?(reply, context_docs)
      return false if reply.to_s.strip.empty? || context_docs.empty?

      ranked   = Reranker.rank(reply, context_docs + [SENTINEL])
      top      = ranked.first
      sentinel = ranked.find { |r| r[:text] == SENTINEL }
      return false if top.nil? || sentinel.nil?

      top[:text] != SENTINEL && (top[:score] - sentinel[:score]) >= MARGIN
    rescue Reranker::Error
      true # safe-default: treat as a response, never silently drop the prompt
    end

    def catalog_hit?(reply, catalog)
      text = reply.to_s.downcase
      Array(catalog).any? { |term| term.present? && text.include?(term.to_s.downcase) }
    end

    def resolve_pronouns(reply, entities)
      return reply.to_s if entities.blank?

      reply.to_s.gsub(PRONOUNS) do |match|
        entities[match.downcase] || entities[match.downcase.to_sym] || match
      end
    end

    private_class_method :picks_context?, :catalog_hit?, :resolve_pronouns
  end
end
