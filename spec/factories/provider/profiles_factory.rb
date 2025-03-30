# frozen_string_literal: true

FactoryBot.define do
  factory :provider_profile, class: "Provider::Profile" do
    name { Faker::Name.name }
    birth_date { Faker::Date.birthday }

    after(:create) do |profile|
      profile.working_hours.setup_default_working_hours
    end
  end
end
