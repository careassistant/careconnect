# frozen_string_literal: true

module Patient
  # tenant model
  # care provider get's a copy of the patients record
  class Record < ApplicationRecord
    include VectorEmbedding
    include PersonalDetails
    include FullAddress
    include PgSearch
    include CodeHashids

    code_prefix "C"
    code_hashids_fields(
      :full_name,
      :email,
      :msisdn,
      :full_address,
      :age,
      :birth_date
    )

    pg_search_scope(
      :search_name,
      against: [:name],
      using: {
        tsearch: {
          dictionary: "english",
          tsvector_column: "tsv_name"
        }
      }
    )

    # NOTE: method created to_string_ai and to_string_json_ai
    to_string :ai,
      attributes: [
        :code,
        :full_name,
        :full_address,
        :msisdn,
        :email,
        :age,
        :birth_date,
        :created_at,
        :updated_at
      ]

    embedding_attributes(
      :code,
      :full_name,
      :full_address,
      :msisdn,
      :email,
      :age,
      :birth_date,
      :created_at,
      :updated_at
    )

    belongs_to :account, optional: true

    # has_many :journals
    # has_many :clinical_tests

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
  end
end
