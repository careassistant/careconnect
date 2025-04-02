# frozen_string_literal: true

FactoryBot.define do
  factory :affiliation do
    association :account
    organization { Organization.current }
    roles { 0 }
  end
end
