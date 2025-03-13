# frozen_string_literal: true

module NeighborSparseVectorEmbedding
  extend ActiveSupport::Concern

  included do
    has_neighbors :embedding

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
      to_json
    end

    private

    def set_embedding
      self.embedding = EmbeddingModel.embed_sparse_vector(embedding_text)
    end
  end

  module ClassMethods
    def sparse_vector_query(text)
      nearest_neighbors(:embedding, EmbeddingModel.embed_sparse_vector(text), distance: "inner_product")
    end
  end

  module EmbeddingModel
    module_function

    MODEL_ID = "opensearch-project/opensearch-neural-sparse-encoding-v1"
    def model
      @model ||= Transformers::AutoModelForMaskedLM.from_pretrained(MODEL_ID)
    end

    def tokenizer
      @tokenizer ||= Transformers::AutoTokenizer.from_pretrained(MODEL_ID)
    end

    def special_token_ids
      @special_token_ids ||= tokenizer.special_tokens_map.map { |_, token| tokenizer.vocab[token] }
    end

    def embed(input)
      feature = tokenizer.call(
        input,
        padding: true,
        truncation: true,
        return_tensors: "pt",
        return_token_type_ids: false
      )

      output = model.call(**feature)[0]
      values = Torch.max(output * feature[:attention_mask].unsqueeze(-1), dim: 1)[0]
      values = Torch.log(1 + Torch.relu(values))

      values[0.., special_token_ids] = 0
      values.to_a
    end

    def embed_sparse_vector(input)
      Neighbor::SparseVector.new(embed(input).first)
    end
  end
end
