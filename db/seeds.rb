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

# NOTE: unconfirmed account
account = create(:account, email: "unconfirmed@example.com")
ap "--------------------------------------"
ap "Unconfirmed Account"
ap "--------------------------------------"
puts account.email.yellow
puts account.confirmation_token.to_s.purple
ap "--------------------------------------"

org.switch!

create_list(:provider_profile, 3)
create_list(:customer_record, 10)

# ap "--------------------------------------"
# ap "Organization messenger_demo string"
# ap "--------------------------------------"
# create(:conversation_record, owner: create(:account))
# puts Organization.current.to_signed_global_id(expires_in: 12.months, for: 'messenger_demo').to_s.purple
# ap "--------------------------------------"

create(:catalog_service, name: 'Haircut', price: Money.new(200_00))
create(:catalog_service, name: 'Face massage', price: Money.new(150_00))
create(:catalog_service, name: 'Hair coloring', price: Money.new(400_00))
create(:catalog_product, name: 'Hair Gel', price: Money.new(100_00))
create(:catalog_product, name: 'Pomade', price: Money.new(350_00))
create(:catalog_product, name: 'Comb', price: Money.new(350_00))
create(:catalog_product, name: 'Shaving Cream', price: Money.new(150_00))
create(:catalog_product, name: 'Razer', price: Money.new(1350_00))

create(:commerce_order, :with_service_item, :checking_out, customer: create(:customer_record))

Commerce::Order
  .where(
    id: [
      create(:commerce_order, :with_service_item, :checking_out, customer: create(:customer_record)),
      create(:commerce_order, :with_service_item, :checking_out, customer: create(:customer_record))
    ].map(&:id)
  )
  .issue_invoice(recipient: create(:customer_record))
  .dispatch_inbound
  .payments
  .in_full_cash!
