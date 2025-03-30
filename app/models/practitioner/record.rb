# frozen_string_literal: true

module Practitioner
  class Record < ApplicationRecord
    include HasManyContacts
    include PersonalDetails
    include Hashid::Rails

    enum :role,
      {owner: 0},
      prefix: :role

    belongs_to :account
    belongs_to :organization

    delegate :schedules, to: :account
  end
end
