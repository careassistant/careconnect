# frozen_string_literal: true

FactoryBot.define do
  factory :commerce_order, class: "Commerce::Order" do
    association :customer, factory: :customer_record
    status { :draft }

    trait :pending do
      status { :pending }
    end

    trait :confirmed do
      status { :confirmed }
    end

    trait :in_progress do
      status { :in_progress }
      in_progress_at { Time.current }
    end

    trait :checking_out do
      to_create do |order|
        order.save!
        order.update_columns(status: "checking_out", checking_out_at: Time.current)
      end
    end

    trait :completed do
      to_create do |order|
        order.save!
        order.update_columns(status: "completed", completed_at: Time.current)
      end
    end

    trait :cancelled do
      cancellation_reason { "Cancelled" }

      to_create do |order|
        order.save!
        order.update_columns(
          status: "cancelled",
          cancelled_at: Time.current,
          cancellation_reason: order.cancellation_reason
        )
      end
    end

    trait :with_service_item do
      after(:build) do |order|
        order.line_items << build(:commerce_order_item, :service, order: order)
      end
    end

    trait :with_product_item do
      after(:build) do |order|
        order.line_items << build(:commerce_order_item, :product, order: order)
      end
    end
  end
end
