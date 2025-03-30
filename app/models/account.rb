# frozen_string_literal: true

class Account < ApplicationRecord
  include ToStringAttributes
  include UserLogin
  include PersonalDetails
  include Hashid::Rails
  include HasManyContacts

  has_many :identities, dependent: :destroy
  has_many :affiliations, dependent: :destroy
  has_many :organizations, through: :affiliations

  def roles
    Organization.current.affiliations.find_by!(account: self).roles
  end
end
