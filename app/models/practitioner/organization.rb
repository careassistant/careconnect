# frozen_string_literal: true

module Practitioner
  class Organization < ApplicationRecord
    include HasManyContacts

    has_many :associates, class_name: 'Practitioner::Record'
  end
end
