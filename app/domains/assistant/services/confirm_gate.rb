# frozen_string_literal: true

module Assistant
  module ConfirmGate
    module_function

    # Exact-keyword fast paths — anchored so "yes and queue Bob" never matches.
    AFFIRMATIVE      = /\A\s*(yes|y|ok|okay|sure|go|do it|proceed|confirm|sige|oo)\s*[.!]?\s*\z/i
    NEGATIVE         = /\A\s*(no|n|cancel|stop|wait|don't|huwag|hindi)\s*[.!]?\s*\z/i
    CONFIRM_REQUEST  = %r{\b(confirm\??|yes/no|y/n|proceed\??|shall i|should i)\b}i
    OPTION_PICK      = /\A\s*\(?([1-9])\)?\s*[.!]?\s*\z/
    OPTION_REQUEST   = /^\s*\(\d+\)\s+\S/
    COSINE_THRESHOLD = 0.7
    # Minimum lead the target centroid must have over the opposite centroid.
    # Absolute thresholds are unreliable with 1024-dim vectors (scores cluster
    # at 0.83–0.93 even for unrelated messages); a relative margin is robust.
    GATE_MARGIN      = 0.01

    def affirmative?(message)
      msg = message.to_s.strip
      return false if msg.empty?
      return true  if AFFIRMATIVE.match?(msg)
      return false if OPTION_PICK.match?(msg) # option digits are never affirmatives

      gate_match?(msg, :affirmative)
    rescue Embedder::Error
      false
    end

    def negative?(message)
      msg = message.to_s.strip
      return false if msg.empty?
      return true  if NEGATIVE.match?(msg)
      return false if OPTION_PICK.match?(msg) # option digits are never negatives

      gate_match?(msg, :negative)
    rescue Embedder::Error
      false
    end

    def confirmation_request?(text)
      CONFIRM_REQUEST.match?(text.to_s) || OPTION_REQUEST.match?(text.to_s)
    end

    # Returns true when `message` picks one of the supplied `options`.
    #
    # Order of checks (fast → slow):
    #   1. If `options` is empty → legacy `OPTION_PICK` regex fallback (bare digit).
    #   2. Exact value match — message.strip equals any option's value.
    #   3. Cosine similarity >= COSINE_THRESHOLD against any option's label
    #      (via Assistant::Embedder).
    #
    # Strict semantics when `options` is non-empty: a message like "5" against
    # options whose values are %w[1 2 3] returns false.
    #
    # Raises Assistant::Embedder::Error if the embedding model fails.
    def option_pick?(message, previous_message)
      msg  = message.to_s.strip
      opts = Array(previous_message&.options || [])

      return true if previous_message.present? && opts.empty? # NOTE: free form confirmation

      return OPTION_PICK.match?(msg) if opts.empty?

      return true if opts.any? { |o| option_value(o) == msg }

      cosine_match?(msg, opts.map { |o| option_label(o) }, threshold: COSINE_THRESHOLD)
    end

    def option_pick(message)
      m = OPTION_PICK.match(message.to_s)
      m && m[1].to_i
    end

    def evaluate(chat, user_message, previous_message)
      return :closed unless pending_signal?(chat)
      return :open if affirmative?(user_message) || option_pick?(user_message, previous_message)

      :closed
    end

    # A "pending" signal exists when either:
    #   - legacy ai_session has a pending_action (v2 / pre-v3 paths), OR
    #   - v3 dispatch child chat is still open (SessionStore.pending?).
    def pending_signal?(chat)
      legacy = chat.ai_session.is_a?(Hash) && chat.ai_session["pending_action"].present?
      legacy || SessionStore.pending?(chat)
    end

    # --- private helpers ---

    def option_value(opt)
      return "" unless opt.is_a?(Hash)

      (opt[:value] || opt["value"]).to_s
    end

    def option_label(opt)
      return "" unless opt.is_a?(Hash)

      (opt[:label] || opt["label"]).to_s
    end

    def gate_match?(msg, category)
      other = category == :affirmative ? :negative : :affirmative
      vec   = Embedder.call(msg)
      score       = cosine(vec, CategoryCentroids.for(category))
      other_score = cosine(vec, CategoryCentroids.for(other))
      (score - other_score) >= GATE_MARGIN
    end

    def cosine_match?(msg, labels, threshold:)
      return false if labels.empty? || msg.empty?

      msg_vec    = Assistant::Embedder.call(msg)
      label_vecs = labels.map { |l| Assistant::Embedder.call(l) }
      label_vecs.any? { |lv| cosine(msg_vec, lv) >= threshold }
    end

    def cosine(vec_a, vec_b)
      return 0.0 unless valid_vectors?(vec_a, vec_b)

      dot  = vec_a.zip(vec_b).sum { |x, y| x * y }
      norm = norm(vec_a) * norm(vec_b)
      return 0.0 if norm.zero?

      dot / norm
    end

    def valid_vectors?(vec_a, vec_b)
      vec_a.is_a?(Array) && vec_b.is_a?(Array) &&
        !vec_a.empty? && !vec_b.empty? &&
        vec_a.size == vec_b.size
    end

    def norm(vec)
      Math.sqrt(vec.sum { |x| x * x })
    end

    private_class_method :gate_match?, :option_value, :option_label, :cosine_match?, :cosine, :valid_vectors?, :norm
  end
end
