# frozen_string_literal: true

FactoryBot.define do
  factory :catalog_service, class: "Catalog::Service" do
    sequence(:name) { |n| "Service #{n}" }
    sequence(:code) { |n| "SVC-#{n}" }
    price { Money.new(150_00) }
    status { :available }

    trait :unavailable do
      status { :unavailable }
    end
  end
end
