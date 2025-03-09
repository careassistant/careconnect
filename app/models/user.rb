# frozen_string_literal: true

class User < ApplicationRecord
  include HasManyContacts
  # include DeviseUser

  has_many :schedules, class_name: 'Calendar::Schedule', as: :owner, dependent: :destroy

  has_many :patients_records, class_name: 'Patient::Record', as: :owner

  def to_s
    [
      first_name,
      last_name
    ].join(' ')
  end
end
