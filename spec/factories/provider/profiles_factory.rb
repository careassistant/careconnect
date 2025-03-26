# frozen_string_literal: true

FactoryBot.define do
  factory :provider_profile, class: "Provider::Profile" do
    sequence(:email) { |n| Faker::Internet.email(name: [first_name, last_name, "-", n].join("-")) }
    name { Faker::Name.name }

    after(:create) do |account|
      account.working_hours.setup_default_working_hours
    end
  end
end
