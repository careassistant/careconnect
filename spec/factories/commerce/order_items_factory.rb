# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_order_item, class: "Commerce::OrderItem" do
    order factory: %i[commerce_order]
    description { "Line item" }
    kind { :service }
    amount_type { :fixed }
    unit_price { Money.new(1000) }
    unit_qty { 1 }

    after(:build, &:compute_amount)

    trait :service do
      kind { :service }
      sequence(:description) { |n| "Service #{n}" }
      catalog_item { Catalog::Service.all&.sample  }
    end

    trait :product do
      kind { :product }
      sequence(:description) { |n| "Product #{n}" }
      catalog_item { Catalog::Product.all&.sample  }
    end

    trait :discount do
      kind { :discount }
      description { "Discount" }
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
