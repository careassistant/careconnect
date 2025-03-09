# frozen_string_literal: true

FactoryBot.define do
  factory :calendar_schedule, class: "Calendar::Schedule" do
    association :owner, factory: [:user]
    status { :open }
    rrule { 'FREQ=DAILY;BYHOUR=9,10,11,14,15,16;BYDAY=MO,TU,WE,TH,FR' }
  end
end
