# frozen_string_literal: true

module Practitioner
  class Account < ApplicationRecord
    include UserLogin
    include PersonalDetails
    include WorkingHourSchedule

    has_many :records
  end
end
