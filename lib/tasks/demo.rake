# frozen_string_literal: true

require Rails.root.join("lib/demo/organization_reseeder")

namespace :demo do
  desc "Wipe and reseed the full demo dataset for an existing organization. " \
       "Usage: bin/rails demo:seed[organization_id] (set FORCE=1 to skip the confirmation prompt)"
  task :seed, [:organization_id] => :environment do |_task, args|
    abort "Usage: bin/rails demo:seed[organization_id]" if args[:organization_id].blank?

    organization = Organization.find(args[:organization_id])

    unless ENV["FORCE"] == "1"
      # Organization#switch doesn't propagate the block's return value (its
      # last statement is Time.zone=), so assign into an outer-scope variable.
      counts = nil
      organization.switch do
        counts = {customers: Customer::Record.count, providers: Provider::Profile.count, orders: Commerce::Order.count}
      end
      print "This will PERMANENTLY DELETE ALL customer, provider, order, invoice, and calendar data " \
            "for '#{organization.name}' (#{organization.tenant_name}) — #{counts[:customers]} customers, " \
            "#{counts[:providers]} providers, #{counts[:orders]} orders — then reseed demo data. " \
            "Continue? [y/N] "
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
