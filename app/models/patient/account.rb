# frozen_string_literal: true

module Patient
  # public model
  class Account < ApplicationRecord
    include UserLogin
    include PersonalDetails
    include Hashid::Rails

    has_many :records, dependent: :destroy
  end
end
