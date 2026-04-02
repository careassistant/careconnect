# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_invoice_item, class: "Commerce::InvoiceItem" do
    association :invoice, factory: :commerce_invoice
    description { Faker::Commerce.product_name }
    kind { :core }
    direction { :debit }
    amount_cents { 1_000_00 }

    trait :core do
      kind { :core }
      direction { :debit }
    end

    trait :charges do
      kind { :charges }
      direction { :debit }
    end

    trait :gratuity do
      kind { :gratuity }
      direction { :debit }
    end

    trait :deduction do
      kind { :deduction }
      direction { :credit }
    end

    trait :commission do
      kind { :commission }
      direction { :debit }
    end
  end
end
