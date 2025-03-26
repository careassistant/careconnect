# frozen_string_literal: true

module Provider
  class Profile < ApplicationRecord
    include VectorEmbedding
    include PersonalDetails
    include PgSearch
  end
end
