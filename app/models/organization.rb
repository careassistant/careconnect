# frozen_string_literal: true

class Organization < ApplicationRecord
  include WorkingHourSchedule
  include HasManyContacts
  include Hashid::Rails

  has_many :affiliations, dependent: :destroy
  has_many :accounts, through: :affiliations

  class << self
    def current
      first
    end
  end
end
