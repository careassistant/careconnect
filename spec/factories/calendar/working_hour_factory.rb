# frozen_string_literal: true

FactoryBot.define do
  factory :calendar_working_hour, class: "Calendar::WorkingHour" do
    wday { Calendar::WDAY[:mon] }
    opening { 9 }
    closing { 17 }
    slots { 1 }
  end
end
