# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_invoice, class: "Commerce::Invoice" do
    status { 1 }
  end
end
