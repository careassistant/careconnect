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
require 'factory_bot'

# Include FactoryBot methods
include FactoryBot::Syntax::Methods

Practitioner::Account.delete_all
Practitioner::Record.delete_all
Practitioner::Organization.delete_all
practitioner = create(:practitioner_account, :with_organizations)

Calendar::Schedule.delete_all
create(:calendar_schedule, owner: practitioner)

Patient::Account.delete_all
Patient::Record.delete_all
Patient::Journal.delete_all
Patient::ClinicalTest.delete_all
create(:patient_account, :with_records)
