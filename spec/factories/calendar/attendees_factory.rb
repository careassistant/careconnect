# frozen_string_literal: true

FactoryBot.define do
  factory :calendar_attendee, class: "Calendar::Attendee" do
    start_at { "2025-03-08 18:47:08" }
  end
end
