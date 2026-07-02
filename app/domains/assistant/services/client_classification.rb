# frozen_string_literal: true

module Assistant
  # Validates an in-browser bi-encoder prediction (category + topic-shift) before
  # the Orchestrator is allowed to trust it. The browser is untrusted input, so a
  # prediction is only honoured when:
  #
  #   * its `version` matches the server's current example-set hash
  #     (CategoryCentroids.version) — a stale or forged bundle fails safe, and
  #   * the claimed `category` is one the frontend can legitimately produce
  #     (CentroidClassifier::INTENT_CATEGORIES).
  #
  # On any miss the relevant reader returns nil and the Orchestrator falls back
  # to its own server-side classification — never a regression, only a skipped
  # embed + LLM call on the trusted path.
  class ClientClassification
    VALID_CATEGORIES = CentroidClassifier::INTENT_CATEGORIES

    def self.from(payload)
      new(payload)
    end

    def initialize(payload)
      @payload = payload.is_a?(Hash) ? payload : {}
    end

    # A recognised intent category symbol, or nil when untrusted / uncertain.
    def category
      return nil unless version_ok?

      symbol = @payload["category"]&.to_sym
      VALID_CATEGORIES.include?(symbol) ? symbol : nil
    end

    # true/false when the browser computed a trusted topic-shift signal, or nil
    # when the signal is absent or untrusted (server falls back to its own pass).
    def topic_shift
      return nil unless version_ok?

      raw = @payload["topic_shift"]
      [true, false].include?(raw) ? raw : nil
    end

    private

    def version_ok?
      @payload["version"].present? && @payload["version"] == CategoryCentroids.version
    end
  end
end
