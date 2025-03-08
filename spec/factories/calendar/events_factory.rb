# frozen_string_literal: true

FactoryBot.define do
  factory :calendar_event, class: "Calendar::Event" do
    start_at { "2025-03-08 18:39:40" }
  end
end
