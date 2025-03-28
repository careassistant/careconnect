# frozen_string_literal: true

FactoryBot.define do
  factory :account do
    name { Faker::Name.name }
    sequence(:email) { |n| Faker::Internet.email(name: [name.parameterize, "-", n].join("-")) }
    password { "123password" }

    before(:create) do |account|
      account.skip_confirmation!
    end

    after(:create) do |account, _evaluator|
      create_list(:affiliation, 1, account: account)
    end
  end
end
