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

[
  Calendar::Schedule,
  Calendar::WorkingHour,
  Calendar::Event,
  Calendar::Attendee,

  Practitioner::Account,
  Practitioner::Record,
  Practitioner::Organization,

  Patient::Account,
  Patient::Record,
  Patient::Journal,
  Patient::ClinicalTest
].map(&:delete_all)

practitioner = create(:practitioner_account, :with_organizations)
practitioner.working_hours.setup_default_working_hours

create(:calendar_schedule, owner: practitioner)

create(:patient_record, :with_account, embedding: nil)
