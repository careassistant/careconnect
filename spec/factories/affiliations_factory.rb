# frozen_string_literal: true

FactoryBot.define do
  factory :affiliation do
    association :account
    association :organization
    roles { 0 }
  end
end
