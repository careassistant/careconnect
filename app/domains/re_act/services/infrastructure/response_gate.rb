# frozen_string_literal: true

module ReAct
  module Infrastructure
    # Decides "is this reply answering the pending prompt, or a new request?"
    # against a fixed set of option labels, via the cross-encoder reranker.
    # Copied from Assistant::ResponseGate — only the bounded-options path;
    # the open-ended prompt/pronoun/catalog machinery is intentionally dropped
    # (confirmations and asks always have fixed option labels here).
    module ResponseGate
      module_function

      SENTINEL = "a different or unrelated task"
      MARGIN   = 0.03

      def response_to_options?(reply, option_labels)
        labels = Array(option_labels).each_with_index.map { |label, i| "#{i + 1}. #{label}" }
        picks_context?(reply, labels)
      end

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

      private_class_method :picks_context?
    end
  end
end
