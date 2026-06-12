# frozen_string_literal: true

# Sequences must exist before seeds run (seed_after_create invokes this file
# inside the switch block, before the yield in Apartment::Tenant.create).
require Rails.root.join("db/migrate/20260322143646_create_commerce_sequences")
CreateCommerceSequences.new.up

return if Catalog::Service.any?

load Rails.root.join("db/seeds/#{Rails.env}.rb")
