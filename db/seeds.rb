# frozen_string_literal: true

# NOTE: run rails db:seed:replant # to clear tables
Rails.logger.level = :info

org = Organization.find_or_initialize_by(name: "Acme", tenant_name: "acme-dev-01")
if org.new_record?
  begin
    Apartment::Tenant.drop(org.tenant_name)
  rescue Apartment::TenantNotFound
    # Tenant doesn't exist yet, so nothing to drop
  end
  org.save!(context: :create_tenant)
  email, password, = Admin.register("su@helloassistant.care")
  # rubocop:disable Rails/Output
  ap "--------------------------------------"
  ap "Admin User"
  ap "--------------------------------------"
  puts email.yellow
  puts password.purple
  ap "--------------------------------------"
  # rubocop:enable Rails/Output
  # WARN: for replant, most likely that the org a new record
  # we return immediately after, db:seed will automatically be called again
  return
end

env_seed = Rails.root.join("db/seeds/#{Rails.env}.rb")
env_seed = Rails.root.join("db/seeds/development.rb") unless env_seed.exist?
load env_seed
