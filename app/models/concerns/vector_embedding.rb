# frozen_string_literal: true

module VectorEmbedding
  extend ActiveSupport::Concern

  include ToStringAttributes

  included do
    connection.execute("SET hnsw.ef_search = 300")

    has_neighbors :embedding # , dimensions: 1024

    before_save :set_embedding

    scope :browse, -> { select(columns.map(&:name) - %w[embedding tsv_name]) }

    self.attributes_for_inspect = columns.map(&:name) - %w[embedding tsv_name]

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
      to_s(*self.class.embedding_attributes, values_only: true)
    end

    private

    def set_embedding
      self.embedding = Model.embed(embedding_text)
    end
  end

  module ClassMethods
    def search_vector(query, limit: 25)
      browse.nearest_neighbors(:embedding, Model.embed(query), distance: "cosine").limit(limit)
    end

    def embedding_attributes(*attributes)
      if attributes.blank?
        @embedding_attributes || columns.filter_map { |column| column.name if column.type == :string }
      else
        @embedding_attributes = attributes
      end
    end

    def hybrid_search(query, match: "name", tolerance: 0.20, limit: 20)
      embedding_str = "[#{VectorEmbedding::Model.embed(query).join(",")}]"
      quoted_embed  = connection.quote(embedding_str)
      quoted_query  = connection.quote(query)
      quoted_match  = connection.quote(match)
      rrf           = Arel::Table.new(:rrf)
      join_rrf_tables = arel_table.join(rrf).on(arel_table[:id].eq(rrf[:id]))

      with(
        query_vec: Arel.sql("SELECT #{quoted_embed}::vector AS vec"),
        bm25: Arel.sql(<<~SQL.squish),
          SELECT id, ROW_NUMBER() OVER () AS rank
          FROM #{table_name}
          WHERE id @@@ paradedb.match(#{quoted_match}, #{quoted_query})
          ORDER BY paradedb.score(id) DESC
          LIMIT #{limit}
        SQL
        vec: Arel.sql(<<~SQL.squish),
          SELECT tbl.id, ROW_NUMBER() OVER (ORDER BY tbl.embedding <=> q.vec) AS rank
          FROM #{table_name} tbl, query_vec q
          WHERE tbl.embedding <=> q.vec <= #{tolerance}
          LIMIT #{limit}
        SQL
        rrf: Arel.sql(<<~SQL.squish)
          SELECT COALESCE(bm25.id, vec.id) AS id,
            COALESCE(1.0 / (60 + bm25.rank), 0) +
            COALESCE(1.0 / (60 + vec.rank), 0) AS rrf_score
          FROM bm25
          FULL OUTER JOIN vec ON bm25.id = vec.id
        SQL
      )
      .select(arel_table[Arel.star], rrf[:rrf_score])
      .joins(join_rrf_tables.join_sources)
      .reorder(rrf[:rrf_score].desc, arel_table[:id].desc)
      .limit(limit)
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
