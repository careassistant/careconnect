# frozen_string_literal: true

FactoryBot.define do
  factory :account do
    name { Faker::Name.name }
    sequence(:email) { |n| Faker::Internet.email(name: [name.parameterize, "-", n].join("-")) }
    password { "123password" }

    transient do
      skip_confirmation { true }
      skip_organization { false }
    end

    before(:create) do |account, eval|
      account.skip_confirmation! if eval.skip_confirmation
    end

    after(:create) do |account|
      create_list(:affiliation, 1, account: account) if account.confirmed?
    end
  end
end
