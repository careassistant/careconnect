# frozen_string_literal: true

FactoryBot.define do
  factory :calendar_event, class: "Calendar::Event" do
    transient do
      booked_date { WorkingHours.next_working_time(1.day.from_now) }
    end

    title { "Booked event" }
    starts_at { |e| e.booked_date }
  end
end
