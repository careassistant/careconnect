# frozen_string_literal: true

module VectorEmbedding
  extend ActiveSupport::Concern

  included do
    has_neighbors :embedding, dimensions: 1024

    before_save :set_embedding

    # def llm
    #   @llm ||= Langchain::LLM::OpenAI.new(
    #     api_key: ENV["OPENAI_API_KEY"],
    #     default_options: {chat_model: "gpt-4o-mini"}
    #   )
    # end
    #
    # def set_embedding
    #   self.embedding ||= llm.embed(text: embedding_text).embedding[0..1023]
    # end

    def embedding_text
      to_json(except: :embedding)
    end

    private

    def set_embedding
      self.embedding = Model.embed(embedding_text)
    end
  end

  module ClassMethods
    def vector_query(text, distance: 'cosine')
      nearest_neighbors(:embedding, Model.embed(text), distance: distance)
      # where("embedding MATCH ? ", Model.embed(text).to_s)
    end
  end

  module Model
    module_function

    # MODEL_ID = "sentence-transformers/all-MiniLM-L6-v2"
    MODEL_ID = "intfloat/multilingual-e5-large"
    def model
      @model ||= Informers.pipeline("embedding", MODEL_ID)
    end

    def embed(input)
      model.call(input)
    end
  end
end
