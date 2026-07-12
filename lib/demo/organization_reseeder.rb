# frozen_string_literal: true

require_relative "seeder"

module Demo
  # Wipes existing tenant-scoped demo content for an organization and
  # reseeds it via Demo::Seeder. Never creates, modifies, or destroys
  # Account/Affiliation records — the organization and its admin account
  # must already exist.
  class OrganizationReseeder
    class NoAdminAccountError < StandardError; end

    attr_reader :organization

    def initialize(organization:)
      @organization = organization
    end

    def call
      organization.switch do
        account = admin_account
        # Atomic: if seeding fails partway (e.g. a transient validation
        # error), the wipe rolls back too, so the org is never left half-wiped.
        ActiveRecord::Base.transaction do
          wipe!
          Demo::Seeder.new(cashier_account: account).call
        end
      end
      self
    end

    private

    def admin_account
      account = organization.affiliations.find { |a| a.roles.admin? }&.account
      if account.nil?
        raise NoAdminAccountError,
          "Organization ##{organization.id} (#{organization.tenant_name}) has no admin affiliation"
      end

      account
    end

    def wipe!
      Commerce::Payment.delete_all
      Commerce::CommissionPayout.delete_all
      Commerce::Commission.delete_all
      Commerce::InvoiceItem.delete_all
      Commerce::Order.destroy_all
      Commerce::Invoice.delete_all
      Commerce::Cashier.delete_all
      Calendar::Event.delete_all
      Calendar::Schedule.delete_all
      Customer::Record.destroy_all
      Provider::Profile.destroy_all
      Catalog::Service.delete_all
      Catalog::Product.delete_all
    end
  end
end
