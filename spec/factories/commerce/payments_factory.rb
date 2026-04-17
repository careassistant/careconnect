# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_payment, class: "Commerce::Payment" do
    invoice factory: %i[commerce_invoice]
    amount_cents { 100_000 }
    add_attribute(:method) { :cash }
    status { :pending }
    tendered_cents { 100_000 }
    change_cents { 0 }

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
