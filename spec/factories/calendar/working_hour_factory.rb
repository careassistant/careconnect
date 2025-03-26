# frozen_string_literal: true

FactoryBot.define do
  factory :calendar_working_hour, class: "Calendar::WorkingHour" do
    wday { :mon }
    opening { 9 }
    closing { 17 }
    slot { 1 }
  end
end
