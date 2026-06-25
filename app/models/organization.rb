# frozen_string_literal: true

class Organization < ApplicationRecord
  include ToStringAttributes
  include WorkingHourSchedule
  include HasManyContacts
  include Hashid::Rails
  include PublicActivity::Common
  include PgSearch

  audited

  pg_search_scope(
    :search_name,
    against: [:name],
    using: {
      tsearch: {
        dictionary: "english",
        tsvector_column: "tsv_name"
      }
    }
  )

  hashid_config alphabet: "ABCDEFGHIJKLMNPQRSTUVWXYZ1234567890", min_hash_length: 5

  enum :plan, {free: 0, paid: 1, enterprise: 2}, prefix: true
  enum :status, {active: 0, disabled: 1}, prefix: true
  flag :addons, %i[]
  attr_readonly :tenant_name
  attr_accessor :account_affiliation

  # INFO: org.affiliations.where_roles(:user).register(email: 'hellofoo@example.com')
  has_many :affiliations, dependent: :destroy do
    def register(account: nil, email: nil)
      account ||= Account.create!(email: email)
      create(account: account)
    end
  end

  has_many :accounts, through: :affiliations

  validates :name, presence: true
  # NOTE: subdomain. It can only contain lowercase letters,
  # the 26 letters of the English alphabet, numbers (0-9),
  # or hyphen/minus signs (-). It must start and end with a letter or number, not a hyphen.
  validates :tenant_name,
    presence: true,
    uniqueness: true,
    length: {minimum: 10},
    format: {with: /\A[a-z0-9][a-z0-9\-]+[a-z0-9]\z/}

  after_initialize :set_address
  before_validation :set_tenant_name, unless: :tenant_name?

  with_options if: -> { validation_context == :create_tenant } do
    before_validation :suffix_tenant_name_address, if: :address?
    before_validation :create_tenant
  end

  after_commit :create_tenant!, if: :create_tenant?
  after_commit :setup_default_working_hours, on: :create

  to_string :signup,
    attributes: [:code, :name, :address]

  def switch
    return nil unless block_given?

    last_locale   = I18n.locale
    last_timezone = Time.zone
    account_affiliation&.update_column(:switched_at, Time.current)
    Apartment::Tenant.switch(tenant_name) do
      switch_tenant_locale_and_timezone
      yield(self)
    end
    I18n.locale   = last_locale
    Time.zone     = last_timezone
  end

  def switch!
    tap do
      account_affiliation&.update_column(:switched_at, Time.current)
      Apartment::Tenant.switch!(tenant_name)
      Current.organization = Organization.current
      switch_tenant_locale_and_timezone
    end
  end

  def switch_tenant_locale_and_timezone
    I18n.locale = locale || :en
    Time.zone   = timezone || "Asia/Manila"
  end

  def set_tenant_name
    self.tenant_name ||= name.to_s.underscore.parameterize
  end

  def create_tenant
    @create_tenant = true
  end

  def create_tenant?
    @create_tenant
  end

  def create_tenant!
    self.class.setup_shared_extensions
    Apartment::Tenant.create(tenant_name) do
      self.class.setup_commerce_seq_numbers
      conn = ActiveRecord::Base.connection
      conn.execute "CREATE SEQUENCE IF NOT EXISTS commerce_orders_receipt_numbers_seq"
      conn.execute "CREATE SEQUENCE IF NOT EXISTS commerce_invoices_receipt_numbers_seq"
    end
  end

  def code
    hashid
  end

  def address
    @address.full_address if address?
  end

  def address=(value)
    set_address
    @address.full_address = value
  end

  def address?
    @address.full_address.present?
  end

  def suffix_tenant_name_address
    suffix = [
      @address&.city,
      @address&.country_code
    ].compact.join(" ").underscore.parameterize
    return if suffix.blank? || tenant_name.include?(suffix)

    self.tenant_name = [tenant_name.to_s, suffix].compact.join("-")
  end

  def set_address
    @address ||= contacts.address!
  end

  def available_assistants
    %w[
      business_operation
      professional_management
    ]
  end

  def setup_default_working_hours
    switch { working_hours.setup_default_working_hours }
  end

  def hashid_salt(value)
    [
      tenant_name,
      Rails.application.secret_key_base,
      value
    ].join
  end

  class << self
    def current
      find_by!(tenant_name: Apartment::Tenant.current) unless public?
    end

    def switch(tenant_name = "public", &)
      if tenant_name == "public"
        Apartment::Tenant.switch(tenant_name, &)
      else
        find_by!(tenant_name: tenant_name).switch(&)
      end
    end

    def public!
      Apartment::Tenant.switch!("public")
    end

    def public?
      Apartment::Tenant.current == "public"
    end

    def setup_shared_extensions
      conn = ActiveRecord::Base.connection
      conn.execute "CREATE SCHEMA IF NOT EXISTS shared_extensions;"
      conn.execute "GRANT usage ON SCHEMA shared_extensions to public;"

      # NOTE: Enable Hstore
      ensure_extension_in_schema(conn, "hstore", "shared_extensions")
      # NOTE: Enable UUID-OSSP
      ensure_extension_in_schema(conn, "uuid-ossp", "shared_extensions")
      # NOTE: Enable vector
      ensure_extension_in_schema(conn, "vector", "shared_extensions")

      # NOTE: Enable pg_search
      conn.execute "CREATE SCHEMA IF NOT EXISTS paradedb;"
      conn.execute "GRANT usage ON SCHEMA paradedb to public;"
      ensure_extension_in_schema(conn, "pg_search", "paradedb")
    end

    def ensure_extension_in_schema(conn, ext_name, schema)
      result = conn.execute(
        "SELECT extnamespace::regnamespace AS schema FROM pg_extension WHERE extname = #{conn.quote(ext_name)}"
      ).first
      if result.nil?
        conn.execute %(CREATE EXTENSION "#{ext_name}" SCHEMA #{schema};)
      elsif result["schema"] != schema
        conn.execute %(ALTER EXTENSION "#{ext_name}" SET SCHEMA #{schema};)
      end
    end

    def setup_commerce_seq_numbers
      conn = ActiveRecord::Base.connection
      conn.execute "CREATE SEQUENCE IF NOT EXISTS commerce_orders_receipt_numbers_seq"
      conn.execute "CREATE SEQUENCE IF NOT EXISTS commerce_invoices_receipt_numbers_seq"
    end
  end
end
