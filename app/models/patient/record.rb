# frozen_string_literal: true

module Patient
  # tenant model
  # care provider get's a copy of the patients record
  class Record < ApplicationRecord
    include PersonalDetails

    belongs_to :account, optional: true

    has_many :journals
    has_many :clinical_tests
  end
end
