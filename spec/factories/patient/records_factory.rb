# frozen_string_literal: true

FactoryBot.define do
  factory :patient_record, class: "Patient::Record" do
    name { Faker::Name.name }
    birth_date { Faker::Date.birthday }
    email { Faker::Internet.email(domain: "example.com") }
    embedding do
      Array.new(1024) { Faker::Number.between(from: -0.9, to: 0.9) }
    end

    trait :with_account do
      after(:create) do |record, _evaluator|
        record.update(account: create(:patient_account))
      end
    end
  end
end
