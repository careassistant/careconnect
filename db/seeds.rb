# frozen_string_literal: true

# This file should ensure the existence of records required to run the application in every environment (production,
# development, test). The code here should be idempotent so that it can be executed at any point in every environment.
# The data can then be loaded with the bin/rails db:seed command (or created alongside the database with db:setup).
#
# Example:
#
#   ["Action", "Comedy", "Drama", "Horror"].each do |genre_name|
#     MovieGenre.find_or_create_by!(name: genre_name)
#   end
require "factory_bot"

# Include FactoryBot methods
include FactoryBot::Syntax::Methods

# NOTE: run rails db:seed:replant # to clear tables
Rails.logger.level = :info

# on public tenant setup facebook page
# MessengerAssistant::FacebookPage.new.setup_get_started if Organization.public?

org = Organization.find_or_initialize_by(name: "Acme", tenant_name: "acme-dev-01")
if org.new_record?
  begin
    Apartment::Tenant.drop(org.tenant_name)
  rescue Apartment::TenantNotFound
  end
  org.save!(context: :create_tenant)
  email, password, = Admin.register("su@helloassistant.care")
  ap "--------------------------------------"
  ap "Admin User"
  ap "--------------------------------------"
  puts email.yellow
  puts password.purple
  ap "--------------------------------------"
  # WARN: for replant, most likely that the org a new record
  # we return immediately after, db:seed will automatically be called again
  return
end

# NOTE: confirmed account
account = create(:account, skip_confirmation: true, name: "foo bar", email: "account@example.com", password: "c@r3C0nnect")
ap "--------------------------------------"
ap "Confirmed Account"
ap "--------------------------------------"
account.skip_confirmation!
account.save!
puts account.email.yellow
puts account.password.purple
ap "--------------------------------------"

# # NOTE: unconfirmed account
# account = create(:account, skip_confirmation: true, name: "", email: "unconfirmed@example.com")
# ap "--------------------------------------"
# ap "Unconfirmed Account"
# ap "--------------------------------------"
# puts account.email.yellow
# puts account.confirmation_token.purple
# ap "--------------------------------------"

org.switch!

# create(:conversation_record, owner: create(:account))
create_list(:provider_profile, 3)
create_list(:customer_record, 10)

ap "--------------------------------------"
ap "Organization messenger_demo string"
ap "--------------------------------------"
puts Organization.current.to_signed_global_id(expires_in: 12.months, for: 'messenger_demo').to_s.purple
ap "--------------------------------------"

# INFO: practitioner/patient seeds below
# --------------------------------------
#
# practitioner = create(:practitioner_account, :with_organizations, :setup_default_working_hours)
#
# create(:calendar_schedule, owner: practitioner)
#
# Patient::Record.transaction do
#   42.times { create(:patient_record) }
# end
