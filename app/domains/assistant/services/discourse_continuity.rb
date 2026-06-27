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
  #
  # NOTE: #response_to? answers a *different* question — is a user reply answering
  # the assistant's prompt vs shifting topic. Embedding cosine cannot separate that
  # (see docs/assistant/answer_vs_shift_investigation.md), so it delegates to
  # Assistant::ResponseGate (a local cross-encoder reranker).
  module DiscourseContinuity
    # Empirically calibrated against intfloat/multilingual-e5-large.
    # See the plan's calibration step — re-tune if the embedding model changes.
    CUE_MARGIN_HIGH = 0.02
    CUE_MARGIN_LOW  = -0.02
    TOPIC_MARGIN    = 0.05

    Score = Struct.new(:cue_margin, :topic_margin, :cont_sim, :new_sim, :topic_sim, keyword_init: true)

    module_function

    # True when `current_message` starts a new topic rather than continuing
    # `previous_message`. Safe-defaults to false (continue) on any embed
    # failure so a transient error never silently drops the user's context.
    #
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

    # Inverse of #topic_shift?. Same INPUT CONTRACT applies: both arguments must
    # be user-content turns and `previous_message` must be the prior USER message
    # (never the assistant's reply). See docs/assistant/discourse_continuity.md §5.1.
    def continuation?(previous_message, current_message)
      !topic_shift?(previous_message, current_message)
    end

    # True when `user_reply` answers the assistant's prompt; false when it shifts
    # topic. Delegates to Assistant::ResponseGate (a local cross-encoder reranker);
    # the path is chosen by what the caller supplies:
    #   - bounded prompt    → pass `options:` (the prompt's option labels)
    #   - open-ended prompt → pass `frame_anchor:` + `prior_user_message:`, plus
    #     optional `catalog:` / `entities:` to recover new-item and anaphoric
    #     continuations.
    #
    # `user_reply` is raw text (or anything coerced by ResponseGate). See
    # docs/assistant/answer_vs_shift_investigation.md for the design and limits.
    def response_to?(user_reply, options: [], frame_anchor: nil, prior_user_message: nil, catalog: [], entities: {})
      if options.present?
        ResponseGate.response_to_options?(user_reply, options)
      else
        ResponseGate.response_to_prompt?(
          user_reply,
          frame_anchor: frame_anchor,
          prior_user_message: prior_user_message,
          catalog: catalog,
          entities: entities
        )
      end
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

    private_class_method :background_centroid, :mean_centroid, :text_of, :cosine
  end
end
