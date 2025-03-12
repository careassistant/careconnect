# frozen_string_literal: true

FactoryBot.define do
  factory :patient_record, class: "Patient::Record" do
    name { Faker::Name.name }
    birth_date { Faker::Date.birthday }
    email { Faker::Internet.email(domain: 'example.com') }
  end
end
