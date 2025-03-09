# frozen_string_literal: true

FactoryBot.define do
  factory :practitioner_record, class: "Practitioner::Record" do
    association :organization, factory: [:practitioner_organization]

    name       { Faker::Name.name }
    birth_date { Faker::Date.birthday }
    role       { :owner }
    summary    { Faker::GreekPhilosophers.quote }
  end
end
