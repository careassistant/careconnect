# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_invoice, class: "Commerce::Invoice" do
    recipient factory: %i[customer_record]
    direction { :inbound }
    status { :draft }
    subtotal_cents { 1_000_00 }
    total_cents { 1_000_00 }

    trait :inbound do
      direction { :inbound }
      recipient factory: %i[customer_record]
    end

    trait :outbound do
      direction { :outbound }
      recipient factory: %i[provider_profile]
    end

    trait :issued do
      status { :issued }
    end

    trait :partially_paid do
      status { :partially_paid }
    end

    trait :paid do
      status { :paid }
    end

    trait :void do
      status { :void }
    end
  end
end
