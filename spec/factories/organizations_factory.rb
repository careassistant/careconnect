# frozen_string_literal: true

FactoryBot.define do
  factory :organization do
    name { [Faker::Company.name, Faker::Company.suffix].join(" ") }
    summary { Faker::Company.catch_phrase }
  end
end
