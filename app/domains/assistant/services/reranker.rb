# frozen_string_literal: true

module Assistant
  # Thin wrapper around a local cross-encoder reranker via the `informers`
  # "reranking" pipeline. Runs entirely in-process — no external API. Scores how
  # well each document matches `query` (sigmoid relevance, 0..1) and returns the
  # documents ranked, highest first.
  #
  # Unlike Assistant::Embedder (a bi-encoder that embeds each text independently),
  # a cross-encoder attends across the (query, document) pair, which is what makes
  # it usable for "does this reply match this option / task". See
  # docs/assistant/answer_vs_shift_investigation.md.
  #
  # Wraps any underlying inference error in Assistant::Reranker::Error.
  module Reranker
    module_function

    Error = Class.new(StandardError)

    MODEL_ID = "jinaai/jina-reranker-v2-base-multilingual"

    # Returns documents ranked by relevance to `query`, highest first:
    #   [{doc_id: Integer, score: Float(0..1), text: String}, ...]
    # Empty query or documents returns [].
    def rank(query, documents)
      docs = Array(documents).map(&:to_s)
      return [] if query.to_s.strip.empty? || docs.empty?

      pipeline.call(query.to_s, docs, return_documents: true)
    rescue => e
      raise Error, "Reranker failed for query=#{query.to_s.truncate(80).inspect}: #{e.message}"
    end

    def pipeline
      @pipeline ||= Informers.pipeline("reranking", MODEL_ID)
    end
  end
end
