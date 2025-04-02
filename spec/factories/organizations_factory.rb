# frozen_string_literal: true

FactoryBot.define do
  factory :organization do
    name { 'Acme' }
    tenant_name { 'acme-test-01' }
    summary { Faker::Company.catch_phrase }

    after(:create) do |org|
      org.working_hours.setup_default_working_hours
    end
  end
end
