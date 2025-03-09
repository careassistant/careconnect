# frozen_string_literal: true

module Patient
  class Account < ApplicationRecord
    include UserLogin
    include PersonalDetails

    has_many :records
  end
end
