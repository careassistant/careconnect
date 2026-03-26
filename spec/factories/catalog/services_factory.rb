# frozen_string_literal: true

FactoryBot.define do
  factory :catalog_service, class: "Catalog::Service" do
    sequence(:name) { |n| "Service #{n}" }
    price { Money.new(1500) }
    status { :available }

    trait :unavailable do
      status { :unavailable }
    end
  end
end
