# frozen_string_literal: true

Faker::Config.locale = "en-US"
FactoryBot.define do
  factory :customer_record, class: "Customer::Record" do
    name { Faker::Name.name }
    birth_date { Faker::Date.birthday }
    email { Faker::Internet.email(name: name) }
    msisdn { Faker::PhoneNumber.cell_phone_in_e164 }

    trait :fixed_code do
      id {'6bc4ca0d-7058-4281-bf99-96dd17c64900' }
      code { 'C23NQ' }
    end
  end
end
