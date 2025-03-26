# frozen_string_literal: true

class Organization < ApplicationRecord
  include HasManyContacts

  has_many :affiliations
  has_many :accounts, through: :affiliations
  has_many :providers, class_name: 'Provider::Profile'
end
