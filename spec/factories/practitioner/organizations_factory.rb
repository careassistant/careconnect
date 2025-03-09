# frozen_string_literal: true

FactoryBot.define do
  factory :practitioner_organization, class: "Practitioner::Organization" do
    name { Faker::Company.name }
    summary { Faker::Company.catch_phrase }
  end
end
