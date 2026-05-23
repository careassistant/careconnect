# frozen_string_literal: true

module Assistant
  # Thin wrapper around the existing `VectorEmbedding::Model` embedder so the
  # Assistant domain can request an embedding for arbitrary text without
  # reaching into the shared concern. Wraps any underlying inference error
  # in `Assistant::Embedder::Error` so callers can rescue one domain-scoped
  # exception class.
  module Embedder
    module_function

    Error = Class.new(StandardError)

    def call(text)
      VectorEmbedding::Model.embed(text.to_s)
    rescue => e
      raise Error, "Embedder failed for text=#{text.to_s.truncate(80).inspect}: #{e.message}"
    end
  end
end
