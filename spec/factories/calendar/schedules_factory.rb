# frozen_string_literal: true

FactoryBot.define do
  factory :calendar_schedule, class: "Calendar::Schedule" do
    title { "Christmas day" }
    rrule { "FREQ=YEARLY;BYMONTH=12;BYMONTHDAY=25" }

    trait :recurring_holiday_tomorrow do
      title { "Today recurring holiday" }
      rrule do
        [
          "FREQ=YEARLY",
          "BYMONTHDAY=#{WorkingHours.next_working_time(1.day.from_now).mday}"
        ].join(";")
      end
    end

    trait :once_holiday do
      title { "Today only holiday" }
      starts_at { WorkingHours.next_working_time(1.day.from_now) }
      rrule do
        [
          "FREQ=DAILY",
          "COUNT=1",
          "BYMONTHDAY=#{starts_at.mday}",
          "BYMONTH=#{starts_at.month}"
        ].join(";")
      end
    end
  end
end
