# frozen_string_literal: true

Faker::Config.locale = "en-US"
FactoryBot.define do
  factory :customer_record, class: "Customer::Record" do
    name { Faker::Name.name }
    birth_date { Faker::Date.birthday }
    email { Faker::Internet.email(name: name) }
    msisdn { Faker::PhoneNumber.cell_phone_in_e164 }

    trait :fixed_code do
      sequence(:id) { |n| n }
      sequence(:code) { |n| "C23NQ#{n}" }
    end
  end
end
