# frozen_string_literal: true

FactoryBot.define do
  factory :affiliation do
    association :account
    organization do
      # NOTE: this is for the let! because on that context
      # there is no current tenant yet
      Organization.first
    end
    roles { 0 }
  end
end
