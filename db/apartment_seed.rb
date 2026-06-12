# frozen_string_literal: true

# Sequences must exist before seeds run (seed_after_create invokes this file
# inside the switch block, before the yield in Apartment::Tenant.create).
Organization.setup_commerce_seq_numbers
Organization.setup_shared_extensions

return if Catalog::Service.any?

load Rails.root.join("db/seeds/#{Rails.env}.rb")
