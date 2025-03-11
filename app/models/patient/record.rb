# frozen_string_literal: true

module Patient
  class Record < ApplicationRecord
    include HasManyContacts
    include PersonalDetails
    include Hashid::Rails

    belongs_to :account, optional: true

    has_many :journals
    has_many :clinical_tests
  end
end
