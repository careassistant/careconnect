# frozen_string_literal: true

module VectorEmbedding
  extend ActiveSupport::Concern

  included do
    connection.execute("SET hnsw.ef_search = 300")

    has_neighbors :embedding, dimensions: 1024

    before_save :set_embedding

    scope :browse, -> { select(attribute_names - ["embedding"]) }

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
      text = []
      self.class.embedding_attributes.each do |attribute|
        value = send(attribute)
        next if value.blank?

        text << [self.class.human_attribute_name(attribute), value.to_s.strip].join(": ")
      end
      text.join("\n")
    end

    private

    def set_embedding
      self.embedding = Model.embed(embedding_text)
    end
  end

  module ClassMethods
    def search_vector(query, limit: 25)
      browse.nearest_neighbors(:embedding, Model.embed(query), distance: "cosine").first(limit)
    end

    def embedding_attributes(*attributes)
      if attributes.blank?
        @embedding_attributes || columns.filter_map { |column| column.name if column.type == :string }
      else
        @embedding_attributes = attributes
      end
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
