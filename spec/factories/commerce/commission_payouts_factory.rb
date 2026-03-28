# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_commission_payout, class: "Commerce::CommissionPayout" do
    association :commission, factory: :commerce_commission
    association :invoice, factory: [:commerce_invoice, :outbound]
    amount_cents { 150_00 }
  end
end
