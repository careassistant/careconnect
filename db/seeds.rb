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

org = Organization.find_or_create_by(name: 'Acme', tenant_name: 'acme-dev-01')
begin
  Apartment::Tenant.create(org.tenant_name)
rescue Apartment::TenantExists
end

org.switch!
create(:conversation_record, owner: create(:account))

3.times { create_list(:provider_profile, 3) }
5.times { create(:customer_record) }

# INFO: practitioner/patient seeds below
# --------------------------

# practitioner = create(:practitioner_account, :with_organizations, :setup_default_working_hours)
#
# create(:calendar_schedule, owner: practitioner)
#
# Patient::Record.transaction do
#   42.times { create(:patient_record) }
# end
