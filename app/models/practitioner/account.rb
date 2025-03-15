# frozen_string_literal: true

module Practitioner
  class Account < ApplicationRecord
    include ToStringAttributes
    include UserLogin
    include PersonalDetails
    include WorkingHourSchedule
    include Hashid::Rails

    has_many :records
  end
end
