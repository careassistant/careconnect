# frozen_string_literal: true

FactoryBot.define do
  factory :user do
    sequence(:email)    { |n| Faker::Internet.email(name: [first_name, last_name, '-', n].join('-')) }
    first_name          { Faker::Name.first_name  }
    last_name           { Faker::Name.last_name }
    password            { "123password" }

    before(:create) do |user|
      user.skip_confirmation!
    end
  end
end
