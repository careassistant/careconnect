# frozen_string_literal: true

module Patient
  # tenant model
  # care provider get's a copy of the patients record
  class Record < ApplicationRecord
    include PersonalDetails
    include FullAddress

    belongs_to :account, optional: true

    # has_many :journals
    # has_many :clinical_tests

    has_neighbors :embedding

    validates :msisdn,
      length: {in: 6..256, allow_blank: true},
      presence: {unless: :email?},
      phone: {
        possible: true,
        allow_blank: true,
        types: [:voip, :mobile],
        country_specifier: ->(_phone) { Country["PH"].alpha2 }
      }

    validates :email,
      length: {in: 6..256, allow_blank: true},
      format: {with: URI::MailTo::EMAIL_REGEXP, allow_blank: true},
      presence: {unless: :msisdn?}

    validates :code, presence: true, uniqueness: true

    attr_readonly :code

    before_validation do
      if new_record?
        year      = Time.zone.now.year * 100
        month     = Time.zone.now.month
        self.code = Hashids.new(
          [
            full_name,
            email,
            msisdn,
            full_address
          ].compact.join(" "),
          3,
          CODE_CHARSET
        ).encode(year + month)
      end
    end

    before_save :set_embedding

    def llm
      @llm ||= Langchain::LLM::OpenAI.new(
        api_key: ENV["OPENAI_API_KEY"],
        default_options: {chat_model: "gpt-4o-mini"}
      )
    end

    def set_embedding
      self.embedding ||= llm.embed(text: embedding_text).embedding[0..1023]
    end

    def embedding_text
      to_json
    end

    class << self
      def embedding_query(text)
        @llm ||= Langchain::LLM::OpenAI.new(
          api_key: ENV["OPENAI_API_KEY"],
          default_options: {chat_model: "gpt-4o-mini"}
        )

        nearest_neighbors(:embedding, @llm.embed(text: text).embedding[0..1023], distance: "euclidean").to_a
      end
    end
  end
end
