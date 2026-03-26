# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_payment, class: "Commerce::Payment" do
    invoice_id { 1 }
  end
end
