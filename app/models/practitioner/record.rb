# frozen_string_literal: true

module Practitioner
  class Record < ApplicationRecord
    include HasManyContacts
    include PersonalDetails

    enum :role, [
      :owner
    ], prefix: :role

    belongs_to :account
    belongs_to :organization

    delegate :schedules, to: :account
  end
end
