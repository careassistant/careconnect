# frozen_string_literal: true

FactoryBot.define do
  factory :calendar_event, class: "Calendar::Event" do
    transient do
      booked_date { 1.hour.from_now }
      to_owner { Organization.current }
    end

    title { "Booked event" }
    starts_at(&:booked_date)
    owner(&:to_owner)

    trait :fixed_queue_id do
      id { 1 }
    end

    trait :queued_customer do
      customer factory: %i[customer_record]

      to_create do |e|
        e.queue_with_details(title: Customer.t(:appointment, name: e.customer.full_name))
        e.save!(context: :queue)
      end
    end

    trait :in_session_customer do
      customer factory: %i[customer_record]

      to_create do |e|
        e.queue_with_details(title: Customer.t(:appointment, name: e.customer.full_name))
        e.save!(context: :queue)
        e.status_in_session!
      end
    end

    trait :tentative_booking do
      customer factory: %i[customer_record]

      to_create do |e|
        e.with_details(title: Customer.t(:appointment, name: e.customer.full_name))
        e.status = :tentative
        e.save!(context: :book)
      end
    end

    trait :occured_session do
      customer factory: %i[customer_record]

      to_create do |e|
        e.queue_with_details(title: Customer.t(:appointment, name: e.customer.full_name))
        e.save!(context: :queue)
        e.status_in_session!
        e.update!(status: :occured, ends_at: e.starts_at + 30.minutes, duration: nil)
      end
    end
  end
end
