# frozen_string_literal: true

# NOTE: run rails db:seed:replant # to clear tables
Rails.logger.level = :info

if Rails.env.development? && Organization.public?
  org = Organization.find_or_initialize_by(name: "Acme Malolos", tenant_name: "acme-dev-01-malolos-ph")
  if org.new_record?
    org.address = 'catmon, malolos bulacan'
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
    ap "--------------------------------------"
    ap "Done"
    ap "--------------------------------------"
    return
  end
end
