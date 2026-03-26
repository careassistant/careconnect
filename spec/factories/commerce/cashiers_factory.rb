# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_cashier, class: "Commerce::Cashier" do
    invoice_id { 1 }
  end
end
