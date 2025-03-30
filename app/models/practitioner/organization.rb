# frozen_string_literal: true

module Practitioner
  class Organization < ApplicationRecord
    include HasManyContacts
    include Hashid::Rails

    has_many :associates, class_name: "Practitioner::Record", dependent: :destroy
  end
end
