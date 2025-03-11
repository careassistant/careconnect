# frozen_string_literal: true

module Patient
  class Account < ApplicationRecord
    include UserLogin
    include PersonalDetails
    include Hashid::Rails

    has_many :records
  end
end
