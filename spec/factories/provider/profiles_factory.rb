# frozen_string_literal: true

FactoryBot.define do
  factory :provider_profile, class: "Provider::Profile" do
    name { Faker::Name.name }
    birth_date { Faker::Date.birthday }

    transient do
      without_default_working_hours { false }
    end

    trait :fixed_code do
      code { 'P23NQ' }
    end

    trait :without_default_working_hours do
      without_default_working_hours { true }
    end

    after(:create) do |profile, evaluator|
      profile.working_hours.setup_default_working_hours unless evaluator.without_default_working_hours
    end
  end
end
