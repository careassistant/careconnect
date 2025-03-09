# frozen_string_literal: true

FactoryBot.define do
  factory :patient_account, class: "Patient::Account" do
    sequence(:email) { |n| Faker::Internet.email(name: [first_name, last_name, '-', n].join('-')) }
    name             { Faker::Name.name  }
    password         { "123password" }

    before(:create) do |user|
      user.skip_confirmation!
    end

    trait :with_records do
      transient do
        record_count { 1 }
      end

      before(:create) do |account, evaluator|
        build_list(:patient_record, evaluator.record_count, account: account)
      end
    end
  end
end
