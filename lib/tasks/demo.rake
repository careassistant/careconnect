# frozen_string_literal: true

# Demo::Seeder (loaded transitively via Demo::OrganizationReseeder) relies on
# FactoryBot and ActiveSupport::Testing::TimeHelpers being required, which
# only happens automatically in the test environment. db/seeds/development.rb
# requires them explicitly before loading Demo::Seeder; do the same here.
require "factory_bot"
require "active_support/testing/time_helpers"
require Rails.root.join("lib/demo/organization_reseeder")

namespace :demo do
  desc "Wipe and reseed the full demo dataset for an existing organization. " \
       "Usage: bin/rails demo:seed[organization_id] (set FORCE=1 to skip the confirmation prompt)"
  task :seed, [:organization_id] => :environment do |_task, args|
    abort "Usage: bin/rails demo:seed[organization_id]" if args[:organization_id].blank?

    organization = Organization.find(args[:organization_id])

    unless ENV["FORCE"] == "1"
      print "This will WIPE demo content for '#{organization.name}' (#{organization.tenant_name}) " \
            "and reseed it. Continue? [y/N] "
      answer = $stdin.gets&.strip
      abort "Aborted." unless answer&.downcase == "y"
    end

    begin
      Demo::OrganizationReseeder.new(organization: organization).call
    rescue Demo::OrganizationReseeder::NoAdminAccountError => e
      abort e.message
    end

    puts "Demo data reseeded for '#{organization.name}' (#{organization.tenant_name})."
  end
end
