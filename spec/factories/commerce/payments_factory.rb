# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_payment, class: "Commerce::Payment" do
    association :invoice, factory: :commerce_invoice
    amount_cents { 1_000_00 }
    add_attribute(:method) { :cash }
    status { :pending }

    trait :completed do
      status { :completed }
    end

    trait :cancelled do
      status { :cancelled }
    end

    trait :failed do
      status { :failed }
    end

    trait :credit_card do
      add_attribute(:method) { :credit_card }
    end

    trait :gcash do
      add_attribute(:method) { :gcash }
    end
  end
end
