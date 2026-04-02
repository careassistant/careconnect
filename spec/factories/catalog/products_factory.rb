# frozen_string_literal: true

FactoryBot.define do
  factory :catalog_product, class: "Catalog::Product" do
    sequence(:name) { |n| "Product #{n}" }
    sequence(:sku) { |n| "SKU-%05d" % n }
    price { Money.new(1000) }
    status { :available }

    trait :out_of_stock do
      status { :out_of_stock }
      stock_count { 0 }
    end

    trait :with_inventory do
      track_inventory { true }
      stock_count { 50 }
      low_stock_threshold { 5 }
    end

    trait :by_weight do
      unit_type { "kg" }
      unit_value { 1 }
      weight_value { 0.5 }
      weight_unit { "kg" }
    end
  end
end
