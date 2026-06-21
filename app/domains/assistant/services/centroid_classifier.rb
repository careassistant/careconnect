# frozen_string_literal: true

module Assistant
  module CentroidClassifier
    CONFIDENCE_THRESHOLD = 0.80
    MARGIN_THRESHOLD     = 0.08
    INTENT_CATEGORIES    = %i[customer_ops session_ops analytics lookup attendance_ops meta].freeze

    module_function

    # Returns a category symbol, :multi, or nil.
    # nil means "not confident — caller should fall back to LLM".
    def classify(message)
      embedding = Embedder.call(message)
      scores    = INTENT_CATEGORIES.index_with do |category|
        cosine_similarity(embedding, CategoryCentroids.for(category))
      end

      sorted = scores.sort_by { |_, v| -v }
      above  = sorted.select { |_, score| score >= CONFIDENCE_THRESHOLD }
      return :multi if above.size >= 2

      top_category, top_score = sorted[0]
      _, second_score         = sorted[1] || [nil, 0.0]
      margin                  = top_score - second_score.to_f

      return top_category if top_score >= CONFIDENCE_THRESHOLD && margin >= MARGIN_THRESHOLD

      nil
    rescue Embedder::Error
      nil
    end

    def cosine_similarity(vec_a, vec_b)
      raise ArgumentError, "Vector dimension mismatch: #{vec_a.size} vs #{vec_b.size}" unless vec_a.size == vec_b.size

      dot       = vec_a.zip(vec_b).sum { |x, y| x * y }
      magnitude = Math.sqrt(vec_a.sum { |x| x**2 }) * Math.sqrt(vec_b.sum { |x| x**2 })
      magnitude.zero? ? 0.0 : dot / magnitude
    end
    private_class_method :cosine_similarity
  end
end
