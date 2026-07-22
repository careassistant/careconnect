# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_commission, class: "Commerce::Commission" do
    association :recipient, factory: :provider_profile
    association :invoice, factory: :commerce_invoice
    status { :pending }
    direction { :debit }
    commission_rate { 15 }
    base_amount_cents { 1_000_00 }
    commission_amount_cents { 150_00 }
    tip_amount_cents { 0 }

    trait :approved do
      status { :approved }
    end

    trait :partially_paid do
      status { :partially_paid }
    end

    trait :paid do
      status { :paid }
    end

    trait :cancelled do
      status { :cancelled }
    end

    trait :credit do
      direction { :credit }
    end

    trait :guarantee do
      guarantee { true }
      base_amount_cents { 0 }
      commission_rate { 0 }
      commission_amount_cents { 500_00 }
    end

    trait :manual do
      manual { true }
      base_amount_cents { 0 }
      commission_rate { 0 }
      commission_amount_cents { 1_840_000 }
      earned_on { Date.current }
    end
  end
end
