# frozen_string_literal: true

module Provider
  class Profile < ApplicationRecord
    include VectorEmbedding
    include PersonalDetails
    include PgSearch
    include WorkingHourSchedule
    include Hashid::Rails
    include HasManyContacts
    include CodeHashids

    code_prefix "P"
    code_hashids_fields(
      :full_name,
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
  end
end
