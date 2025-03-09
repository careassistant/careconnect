# frozen_string_literal: true

FactoryBot.define do
  factory :practitioner_account, class: "Practitioner::Account" do
    sequence(:email) { |n| Faker::Internet.email(name: [first_name, last_name, '-', n].join('-')) }
    name             { Faker::Name.name  }
    password         { "123password" }

    before(:create) do |user|
      user.skip_confirmation!
    end

    trait :with_organizations do
      transient do
        organization_count { 1 }
      end

      before(:create) do |account, evaluator|
        build_list(:practitioner_record, evaluator.organization_count, account: account)
      end
    end
  end
end
