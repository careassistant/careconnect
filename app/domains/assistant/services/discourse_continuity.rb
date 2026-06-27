# frozen_string_literal: true

module Assistant
  # Embedding-only (no LLM) detector for whether the latest user message
  # *continues* the prior turn's subject or *shifts* to a new topic.
  #
  # Naive cosine between the two raw messages inverts on the cases that matter:
  # an elliptical follow-up ("compare from last week") shares few tokens with
  # its antecedent yet is a continuation, while a self-contained new request
  # that reuses a template ("report avg revenue" after "report avg session
  # duration") looks topically *similar* yet is a shift. And multilingual-e5
  # clusters everything at cos 0.83-0.93 (see ConfirmGate), so absolute
  # thresholds are unreliable.
  #
  # So the primary signal is discourse *shape*, measured as a relative margin
  # against two contrastive centroids (the proven ConfirmGate idiom):
  #
  #   cue_margin   = cos(curr, :continuation) - cos(curr, :new_request)
  #   topic_margin = cos(curr, prev) - cos(curr, BACKGROUND)
  #
  # Decision mirrors CentroidClassifier's threshold/margin/defer shape:
  #   strong cue  -> continuation
  #   weak   cue  -> shift
  #   ambiguous   -> lean on topical overlap with the prior turn.
  module DiscourseContinuity
    # Empirically calibrated against intfloat/multilingual-e5-large.
    # See the plan's calibration step — re-tune if the embedding model changes.
    CUE_MARGIN_HIGH = 0.02
    CUE_MARGIN_LOW  = -0.02
    TOPIC_MARGIN    = 0.05

    Score = Struct.new(:cue_margin, :topic_margin, :cont_sim, :new_sim, :topic_sim, keyword_init: true)

    module_function

    # NOTE:
    # True when `current_message` starts a new topic rather than continuing
    # `previous_message`. Safe-defaults to false (continue) on any embed
    # failure so a transient error never silently drops the user's context.
    #
    # WARN:
    # INPUT CONTRACT: both arguments must be *user-content* turns. This models
    # the user's own subject thread, so `previous_message` must be the prior
    # USER message — NOT the assistant's reply. Do not pass
    # Orchestrator#previous_message (it is the last assistant message, whose
    # `content` is a JSON blob); assistant replies are not valid anchors, and
    # answers to a pending confirmation/option-pick belong to ConfirmGate, not
    # here. See docs/assistant/discourse_continuity.md §5.1.
    def topic_shift?(previous_message, current_message)
      curr = text_of(current_message)
      return false if curr.empty?            # nothing to compare → not a shift
      return true if text_of(previous_message).empty? # no prior context → fresh topic

      s = score(previous_message, current_message)
      return false if s.cue_margin >= CUE_MARGIN_HIGH # clearly a follow-up
      return true if s.cue_margin <= CUE_MARGIN_LOW  # clearly self-contained

      s.topic_margin < TOPIC_MARGIN                    # ambiguous → topical overlap breaks the tie
    rescue Embedder::Error
      false
    end

    # WARN:
    # Inverse of #topic_shift?. Same INPUT CONTRACT applies: both arguments must
    # be user-content turns and `previous_message` must be the prior USER message
    # (never the assistant's reply). See docs/assistant/discourse_continuity.md §5.1.
    def continuation?(previous_message, current_message)
      !topic_shift?(previous_message, current_message)
    end

    # True when `user_reply` answers the assistant's question/confirmation in
    # `assistant_prompt`; false when it shifts topic. Both args are RAW TEXT —
    # pass the prompt's human text (Assistant::Message#resolve_text), NOT its raw
    # JSON content. No ConfirmGate / options here: bounded replies (yes/no/picks)
    # are simply *not self-contained*, so they fall into the "response" default.
    #
    # A reply is a SHIFT only when two vector signals agree — it reads as a
    # self-contained new request AND it leaves the prompt's subject. Everything
    # else (elliptical/value-like replies, on-topic refinements, low-confidence
    # text) is the answer. Bias is default-safe toward "response".
    # See docs/assistant/discourse_continuity.md §5.2.
    def response_to?(assistant_prompt, user_reply)
      reply  = text_of(user_reply)
      prompt = text_of(assistant_prompt)
      return false if reply.empty? || prompt.empty?

      !(standalone_request?(reply) && !adheres_to_prompt?(reply, prompt))
    rescue Embedder::Error
      true # safe-default: treat as a response, never silently drop the open prompt
    end

    # Exposes the raw features for logging / threshold tuning.
    def score(previous_message, current_message)
      curr_vec = Embedder.call(text_of(current_message))
      prev_vec = Embedder.call(text_of(previous_message))

      cont_sim  = cosine(curr_vec, CategoryCentroids.for(:continuation))
      new_sim   = cosine(curr_vec, CategoryCentroids.for(:new_request))
      topic_sim = cosine(curr_vec, prev_vec)

      Score.new(
        cue_margin: cont_sim - new_sim,
        topic_margin: topic_sim - cosine(curr_vec, background_centroid),
        cont_sim: cont_sim,
        new_sim: new_sim,
        topic_sim: topic_sim
      )
    end

    # --- private helpers ---

    # Does `text` read as a self-contained NEW request (→ shift) rather than an
    # elliptical/value-like answer (→ response)? Two agreeing vector signals:
    #   1. cue_margin leans :new_request (discourse shape), AND
    #   2. it resolves to a confident standalone intent (CentroidClassifier ≠ nil).
    # The cue_margin guard runs first so the common "not self-contained" reply
    # costs a single embedding (the classifier call is skipped).
    def standalone_request?(text)
      return false if cue_margin(text) > CUE_MARGIN_LOW
      category = CentroidClassifier.classify(text)
      !category.nil? && category != :multi
    end

    # Prompt-aware RESCUE signal: does the reply stay on the prompt's subject?
    # One-way only — it keeps a reply a response, never flips one into a shift —
    # because the anchor is a QUESTION whose embedding is dominated by
    # interrogative phrasing, making it the weaker signal (same caveat as
    # topic_margin generally). `prompt` is raw text.
    def adheres_to_prompt?(reply, prompt)
      topic_margin(reply, prompt) >= TOPIC_MARGIN
    end

    # Single-message variant of the `score` cue margin.
    def cue_margin(text)
      vec = Embedder.call(text)
      cosine(vec, CategoryCentroids.for(:continuation)) - cosine(vec, CategoryCentroids.for(:new_request))
    end

    # Margin-normalized topical overlap of `curr` with `prev` (both raw text).
    def topic_margin(curr, prev)
      curr_vec = Embedder.call(curr)
      cosine(curr_vec, Embedder.call(prev)) - cosine(curr_vec, background_centroid)
    end

    # Mean of the intent centroids: a generic baseline that normalizes away the
    # 0.83-0.93 cosine inflation so topic_margin reflects real overlap.
    def background_centroid
      @background_centroid ||= mean_centroid(
        CentroidClassifier::INTENT_CATEGORIES.map { |c| CategoryCentroids.for(c) }
      )
    end

    def mean_centroid(vectors)
      size  = vectors.size.to_f
      means = vectors.transpose.map { |column| column.sum / size }
      CategoryCentroids.normalize(means)
    end

    def text_of(message)
      return "" if message.nil?
      return message.content.to_s.strip if message.respond_to?(:content)

      message.to_s.strip
    end

    def cosine(vec_a, vec_b)
      dot       = vec_a.zip(vec_b).sum { |x, y| x * y }
      magnitude = Math.sqrt(vec_a.sum { |x| x**2 }) * Math.sqrt(vec_b.sum { |x| x**2 })
      magnitude.zero? ? 0.0 : dot / magnitude
    end

    private_class_method :standalone_request?, :adheres_to_prompt?, :cue_margin, :topic_margin,
      :background_centroid, :mean_centroid, :text_of, :cosine
  end
end
