# frozen_string_literal: true

module Provider
  class Profile < ApplicationRecord
    include VectorEmbedding
    include PersonalDetails
    include PgSearch
    include WorkingHourSchedule
    include Hashid::Rails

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

  end
end
