# frozen_string_literal: true

class Account < ApplicationRecord
  include ToStringAttributes
  include UserLogin
  include PersonalDetails
  include Hashid::Rails
  include HasManyContacts
  include PublicActivity::Common

  audited

  hashid_config alphabet: "BCDEFGHIJKLMNOPQRSTUVWXYZ1234567890", min_hash_length: 6

  to_string :chat,
    locale: false,
    attributes: [
      :hashid,
      :name,
      :first_name
    ]

  has_many :identities, as: :user, dependent: :destroy
  # NOTE: including Hashid::Rails overrides has_many to extend association proxies with
  # Hashid::Rails::ClassMethods, so affiliations.find_by_hashid uses the gem's salt (table name)
  # instead of our HashID concern's org-specific salt. Always call Affiliation.find_by_hashid directly.
  has_many :affiliations, dependent: :destroy
  has_many :organizations, through: :affiliations
  has_many :chats, class_name: 'Assistant::Chat', dependent: :destroy
  has_many :messages, class_name: 'Assistant::Message', dependent: :destroy

  has_many :my_activities, as: :owner, class_name: "PublicActivity::Activity"

  has_one :open_cashier,  -> { open }, class_name: 'Commerce::Cashier'

  to_string :signup,
    attributes: [:code, :full_name]

  def roles
    Organization.current.affiliations.find_by!(account: self).roles
  end

  def first_name_required?
    confirmed?
  end

  def last_name_required?
    confirmed?
  end

  def password_required?
    if validation_context == :web
      true
    else
      identities.any?
    end
  end

  def code
    hashid
  end

  def current_tenant_name
    super || current_tenant&.tenant_name
  end

  def current_tenant
    current = affiliations.current
    current.affiliated_organization
  end
end
