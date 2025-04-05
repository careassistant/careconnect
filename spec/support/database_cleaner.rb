RSpec.configure do |config|
  TENANT_NAME = "acme-test-01"

  config.before(:suite) do
    DatabaseCleaner.clean_with(:truncation)
    DatabaseCleaner.strategy = :transaction

    begin
      Apartment::Tenant.create(TENANT_NAME)
    rescue
      nil
    end

    Organization.create!(name: "Acme", tenant_name: TENANT_NAME)
  end

  config.around(:example) do |example|
    # INFO: Start transaction for this test
    DatabaseCleaner.start
    # INFO: basically on test environment, we are always on acme-test-01
    # except if the example is tagged as public_tenant
    Apartment::Tenant.switch!(TENANT_NAME) unless example.metatdata[:public_tenant]

    example.run

    # INFO: Reset tentant back to `public`
    Apartment::Tenant.reset
    # INFO: Rollback transaction
    DatabaseCleaner.clean
  end
end
