# frozen_string_literal: true

FactoryBot.define do
  factory :patient_account, class: "Patient::Account" do
    name { Faker::Name.name }
    sequence(:email) { |n| Faker::Internet.email(name: [name.parameterize, "-", n].join("-")) }
    password { "123password" }

    before(:create) do |user|
      user.skip_confirmation!
    end

    trait :with_records do
      transient do
        record_count { 1 }
      end

      after(:create) do |account, evaluator|
        create_list(:patient_record, evaluator.record_count, account: account)
      end
    end
  end
end
