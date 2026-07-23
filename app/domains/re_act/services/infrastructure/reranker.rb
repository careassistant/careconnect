# frozen_string_literal: true

module ReAct
  module Infrastructure
    # Thin wrapper over the local `informers` cross-encoder reranker.
    # Copied from Assistant::Reranker to keep the ReAct domain self-contained
    # (no new Assistant:: dependency). No API call.
    module Reranker
      module_function

      Error = Class.new(StandardError)

      MODEL_ID = "jinaai/jina-reranker-v2-base-multilingual"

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
end
