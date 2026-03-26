# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_order_item, class: "Commerce::OrderItem" do
    association :order, factory: :commerce_order
    description { "Line item" }
    kind { :service }
    direction { :credit }
    amount_type { :fixed }
    unit_price { Money.new(1000) }
    unit_qty { 1 }

    trait :service do
      kind { :service }
      sequence(:description) { |n| "Service #{n}" }
    end

    trait :product do
      kind { :product }
      sequence(:description) { |n| "Product #{n}" }
    end

    trait :discount do
      kind { :discount }
      description { "Discount" }
      direction { :debit }
    end

    trait :tax do
      kind { :tax }
      description { "Tax" }
    end

    trait :tip do
      kind { :tip }
      description { "Tip" }
    end

    trait :percentage do
      amount_type { :percentage }
      unit_price { Money.new(12) } # 12%
      base_amount { Money.new(10_000) }
    end
  end
end
