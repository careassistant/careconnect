# frozen_string_literal: true

FactoryBot.define do
  factory :calendar_event, class: "Calendar::Event" do
    transient do
      booked_date { WorkingHours.next_working_time(1.hour.from_now) }
    end

    title { "Booked event" }
    starts_at { |e| e.booked_date }

    trait :queued_customer do
      association :customer, factory: :customer_record

      starts_at { Time.zone.now }
      to_create do |e|
        e.queue_with_details(title: Customer.t(:appointment, name: e.customer.full_name))
        e.save!(context: :queue)
      end
    end
  end
end
