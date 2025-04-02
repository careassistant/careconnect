RSpec.configure do |config|
  TENANT_NAME = 'acme-test-01'

  config.before(:suite) do
    DatabaseCleaner.clean_with(:truncation)
    DatabaseCleaner.strategy = :transaction

    Apartment::Tenant.create(TENANT_NAME) rescue nil

    Organization.create!(name: 'Acme', tenant_name: TENANT_NAME)
  end

  config.before(:each) do
    # INFO: Start transaction for this test
    DatabaseCleaner.start
    # INFO: basically on test environment, we are always on test_01
    Apartment::Tenant.switch!(TENANT_NAME)
  end

  config.after(:each) do
    # INFO: Reset tentant back to `public`
    Apartment::Tenant.reset
    # INFO: Rollback transaction
    DatabaseCleaner.clean
  end
end
