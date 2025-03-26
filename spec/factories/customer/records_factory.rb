# frozen_string_literal: true

FactoryBot.define do
  factory :customer_record, class: "Customer::Record" do
    name { Faker::Name.name }
    birth_date { Faker::Date.birthday }
    email { Faker::Internet.email(name: name) }
  end
end
