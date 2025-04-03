# frozen_string_literal: true

class Organization < ApplicationRecord
  include WorkingHourSchedule
  include HasManyContacts
  include Hashid::Rails

  enum :plan, {free: 0, paid: 1, enterprise: 2}, prefix: true
  enum :status, {active: 0, disabled: 1}, prefix: true
  flag :addons, %i[]

  has_many :affiliations, dependent: :destroy
  has_many :accounts, through: :affiliations

  validates :name, presence: true
  # NOTE: subdomain. It can only contain lowercase letters,
  # the 26 letters of the English alphabet, numbers (0-9),
  # or hyphen/minus signs (-). It must start and end with a letter or number, not a hyphen.
  validates :tenant_name, uniqueness: true, format: {with: /\A[a-z0-9][a-z0-9\-]+[a-z0-9]\z/}

  def switch
    return nil unless block_given?

    last_locale   = I18n.locale
    last_timezone = Time.zone
    Apartment::Tenant.switch(tenant_name) do
      switch_tenant_locale_and_timezone
      yield(self)
    end
    I18n.locale   = last_locale
    Time.zone     = last_timezone
  end

  def switch!
    tap do
      Apartment::Tenant.switch!(tenant_name)
      switch_tenant_locale_and_timezone
    end
  end

  def switch_tenant_locale_and_timezone
    I18n.locale = locale || :en
    Time.zone   = timezone || "Asia/Manila"
  end

  class << self
    def current
      find_by!(tenant_name: Apartment::Tenant.current)
    end

    # def public!
    #   Apartment::Tenant.switch!("public")
    # end
    #
    # def public?
    #   Apartment::Tenant.current == "public"
    # end
  end
end
