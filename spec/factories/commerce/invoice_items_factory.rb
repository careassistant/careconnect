# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_invoice_item, class: "Commerce::InvoiceItem" do
    invoice_id { 1 }
  end
end
