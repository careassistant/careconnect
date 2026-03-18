# frozen_string_literal: true

FactoryBot.define do
  factory :calendar_event, class: "Calendar::Event" do
    transient do
      booked_date { 1.hour.from_now }
      to_owner { Organization.current }
    end

    title { "Booked event" }
    starts_at { |e| e.booked_date }
    owner { |e| e.to_owner }

    trait :fixed_queue_id do
      sequence(:id) { |n| n + 122 }
    end

    trait :queued_customer do
      association :customer, factory: :customer_record

      to_create do |e|
        e.queue_with_details(title: Customer.t(:appointment, name: e.customer.full_name))
        e.save!(context: :queue)
      end
    end

    trait :in_session_customer do
      association :customer, factory: :customer_record

      to_create do |e|
        e.queue_with_details(title: Customer.t(:appointment, name: e.customer.full_name))
        e.save!(context: :queue)
        e.status_in_session!
      end
    end
  end
end
