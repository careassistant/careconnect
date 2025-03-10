# frozen_string_literal: true

FactoryBot.define do
  factory :calendar_schedule, class: "Calendar::Schedule" do
    title { 'Christmas day' }
    rrule { 'FREQ=YEARLY;BYMONTH=12;BYMONTHDAY=25' }

    trait :recurring_holiday_tomorrow do
      title { 'Today recurring holiday' }
      rrule { "FREQ=YEARLY;BYMONTHDAY=#{WorkingHours.next_working_time(1.day.from_now).mday}" }
    end

    trait :once_holiday do
      transient do
        date { WorkingHours.next_working_time(1.day.from_now) }
      end

      title { 'Today only holiday' }
      rrule do |eval|
        date = eval.date
        [
          'FREQ=DAILY',
          'COUNT=1',
          "BYMONTHDAY=#{date.mday}",
          "BYMONTH=#{date.month}",
        ].join(';')
      end
    end
  end
end
