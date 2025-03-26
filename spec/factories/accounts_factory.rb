# frozen_string_literal: true

FactoryBot.define do
  factory :account do
    sequence(:email) { |n| Faker::Internet.email(name: [first_name, last_name, "-", n].join("-")) }
    name { Faker::Name.name }
    password { "123password" }

    before(:create) do |account|
      account.skip_confirmation!
    end

    after(:create) do |account, _evaluator|
      create_list(:affiliation, 1, account: account)
    end
  end
end
