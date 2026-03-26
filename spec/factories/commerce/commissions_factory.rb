# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_commission, class: "Commerce::Commission" do
    invoice_id { 1 }
  end
end
