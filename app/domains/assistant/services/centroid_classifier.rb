# frozen_string_literal: true

module Assistant
  module CentroidClassifier
    TEMPERATURE           = 20.0
    PROBABILITY_THRESHOLD = 0.38  # top category must reach this share to win
    PROBABILITY_MARGIN    = 0.15  # top must lead second by this many percentage points
    MULTI_MIN_PROBABILITY = 0.20  # both top categories need this share for :multi
    MULTI_MAX_MARGIN      = 0.10  # top two must be within this pp gap for :multi

    # Second-chance nearest-example pass: raw-cosine thresholds (not softmax).
    NEAREST_EXAMPLE_THRESHOLD = 0.55  # closest example must reach this cosine to win
    NEAREST_EXAMPLE_MARGIN    = 0.05  # closest must lead the runner-up category by this much

    INTENT_CATEGORIES = %i[customer_ops session_ops analytics lookup attendance_ops meta].freeze

    module_function

    # Returns a category symbol, :multi, or nil.
    # nil means "not confident — caller should fall back to LLM".
    def classify(message)
      embedding = Embedder.call(message)
      result    = centroid_classify(embedding)
      return result if result

      nearest_example_classify(embedding)
    rescue Embedder::Error
      nil
    end

    # Pass 1: mean-centroid scoring (unchanged behavior). category | :multi | nil.
    def centroid_classify(embedding)
      scores = INTENT_CATEGORIES.index_with do |category|
        cosine_similarity(embedding, CategoryCentroids.for(category))
      end

      probs  = softmax_probabilities(scores)
      sorted = probs.sort_by { |_, p| -p }

      top_category, top_prob = sorted[0]
      _, second_prob         = sorted[1] || [nil, 0.0]
      margin                 = top_prob - second_prob.to_f

      return :multi if top_prob >= MULTI_MIN_PROBABILITY &&
        second_prob >= MULTI_MIN_PROBABILITY &&
        margin < MULTI_MAX_MARGIN

      return top_category if top_prob >= PROBABILITY_THRESHOLD && margin >= PROBABILITY_MARGIN

      nil
    end
    private_class_method :centroid_classify

    # Pass 2: nearest-example (max-pooling) scoring on raw cosine. category | nil.
    # Runs only on pass-1 nil, so it can only convert former LLM fallbacks.
    def nearest_example_classify(embedding)
      best = INTENT_CATEGORIES.index_with do |category|
        CategoryCentroids.example_embeddings(category)
          .map { |example| cosine_similarity(embedding, example) }
          .max
      end

      sorted              = best.sort_by { |_, score| -score }
      top_category, top   = sorted[0]
      _, second           = sorted[1] || [nil, -1.0]

      return top_category if top >= NEAREST_EXAMPLE_THRESHOLD &&
        (top - second) >= NEAREST_EXAMPLE_MARGIN

      nil
    end
    private_class_method :nearest_example_classify

    def softmax_probabilities(scores)
      max        = scores.values.max
      exp_scores = scores.transform_values { |s| Math.exp((s - max) * TEMPERATURE) }
      total      = exp_scores.values.sum
      exp_scores.transform_values { |e| e / total }
    end
    private_class_method :softmax_probabilities

    def cosine_similarity(vec_a, vec_b)
      raise ArgumentError, "Vector dimension mismatch: #{vec_a.size} vs #{vec_b.size}" unless vec_a.size == vec_b.size

      dot       = vec_a.zip(vec_b).sum { |x, y| x * y }
      magnitude = Math.sqrt(vec_a.sum { |x| x**2 }) * Math.sqrt(vec_b.sum { |x| x**2 })
      magnitude.zero? ? 0.0 : dot / magnitude
    end
    private_class_method :cosine_similarity
  end
end
