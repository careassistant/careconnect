# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_cashier, class: "Commerce::Cashier" do
    association :account
    state { :open }
    opening_cash_cents { 0 }

    trait :closed do
      state { :closed }
      closing_cash_cents { 0 }
    end
  end
end
