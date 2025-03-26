# frozen_string_literal: true

module Customer
  class Record < ApplicationRecord
    include VectorEmbedding
    include PersonalDetails
    include FullAddress
    include PgSearch

    pg_search_scope(
      :search_name,
      against: [ :name ],
      using: {
        tsearch: {
          dictionary: "english",
          tsvector_column: "tsv_name"
        }
      }
    )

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
        self.code = Hashids.new(
          [
            full_name,
            email,
            msisdn,
            full_address,
            age,
            birth_date
          ].compact.join(" "),
          3,
          CODE_CHARSET
        ).encode(Time.zone.now.year)
      end
    end
  end
end
