# frozen_string_literal: true

module Customer
  class Record < ApplicationRecord
    include VectorEmbedding
    include PersonalDetails
    include FullAddress
    include PgSearch
  end
end
