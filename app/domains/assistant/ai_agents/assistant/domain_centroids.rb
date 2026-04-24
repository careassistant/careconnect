# frozen_string_literal: true

module Assistant
  module DomainCentroids
    DOMAIN_EXAMPLES = {
      calendar: [
        "show waiting list",
        "show queue",
        "who is waiting",
        "queue John",
        "add patient to queue",
        "queue new customer Maria",
        "start session",
        "start session for John",
        "begin session Q9iE5",
        "finish session",
        "end session",
        "complete session Q9iE5",
        "in session list",
        "who is in session",
        "show in-session list"
      ],
      commerce: [
        "add service to order",
        "add SVC-001 to ORD-2026-0001",
        "remove line item",
        "void SVC-001 from order",
        "finalize checkout",
        "complete order",
        "finalize ORD-2026-0001",
        "add product PRD-001 to order",
        "checkout"
      ],
      conversational: [
        "hello",
        "hi",
        "good morning",
        "how are you",
        "what can you do",
        "help",
        "thank you",
        "thanks",
        "show today's summary",
        "give me a report",
        "daily report",
        "who is available today",
        "today's overview",
        "status report",
        "what happened today",
        "show dashboard"
      ]
    }.freeze

    module_function

    def for(domain)
      centroids[domain] ||= compute_centroid(DOMAIN_EXAMPLES.fetch(domain))
    end

    def preload!
      DOMAIN_EXAMPLES.each_key { |domain| self.for(domain) }
    end

    def centroids
      @centroids ||= {}
    end

    def compute_centroid(examples)
      embeddings = examples.map { |e| VectorEmbedding::Model.embed(e) }
      dimension  = embeddings.first.size
      sum        = Array.new(dimension, 0.0)
      embeddings.each do |emb|
        emb.each_with_index { |v, i| sum[i] += v }
      end
      normalize(sum.map { |v| v / embeddings.size })
    end

    def normalize(vector)
      magnitude = Math.sqrt(vector.sum { |v| v**2 })
      return vector if magnitude.zero?

      vector.map { |v| v / magnitude }
    end
  end
end
