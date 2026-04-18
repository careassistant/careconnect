# frozen_string_literal: true

module Assistant
  module IntentClassifier
    CONFIDENCE_THRESHOLD = 0.72
    MARGIN_THRESHOLD     = 0.08

    Result = Data.define(:domain, :score, :margin, :confident?)

    module_function

    def classify(message)
      embedding = VectorEmbedding::Model.embed(message)
      scores    = DomainCentroids::DOMAIN_EXAMPLES.keys.index_with do |domain|
        cosine_similarity(embedding, DomainCentroids.for(domain))
      end

      sorted                       = scores.sort_by { |_, v| -v }
      top_domain, top_score        = sorted[0]
      _second_domain, second_score = sorted[1] || [nil, 0.0]
      margin                       = top_score - second_score.to_f

      Result.new(
        domain: top_domain,
        score: top_score,
        margin:,
        confident?: top_score >= CONFIDENCE_THRESHOLD && margin >= MARGIN_THRESHOLD
      )
    end

    def cosine_similarity(vec_a, vec_b)
      dot       = vec_a.zip(vec_b).sum { |x, y| x * y }
      magnitude = Math.sqrt(vec_a.sum { |x| x**2 }) * Math.sqrt(vec_b.sum { |x| x**2 })
      magnitude.zero? ? 0.0 : dot / magnitude
    end
  end
end
