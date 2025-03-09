# frozen_string_literal: true

module Practitioner
  class Account < ApplicationRecord
    include UserLogin
    include PersonalDetails

    has_many :records

    has_many :schedules, class_name: 'Calendar::Schedule', as: :owner
  end
end
