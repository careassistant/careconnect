# frozen_string_literal: true

FactoryBot.define do
  factory :calendar_schedule, class: "Calendar::Schedule" do
    title { "Christmas day" }
    rrule { "FREQ=YEARLY;BYMONTH=12;BYMONTHDAY=25" }

    trait :recurring_holiday_tomorrow do
      title { "Tomorrow recurring holiday" }
      rrule do
        start = Time.zone.now + 1.day
        schedule = IceCube::Schedule.new(start, end_time: start + 1.year)
        schedule.add_recurrence_rule IceCube::Rule.yearly.day_of_month(start.mday).until(1.year.from_now)
        schedule.to_ical
      end
    end

    trait :once_holiday do
      title { "Today only holiday" }
      starts_at { WorkingHours.next_working_time(1.day.from_now) }
      rrule do
        start    = 1.day.from_now
        schedule = IceCube::Schedule.new(start, end_time: start + 1.year)
        schedule.add_recurrence_rule IceCube::Rule.monthly.day_of_month(start.mday).count(1)
        schedule.to_ical
      end
    end

    trait :holiday_tomorrow do
      title { "Tomorrow only holiday" }
      starts_at { WorkingHours.next_working_time(1.day.from_now) }
      rrule do
        start = Time.zone.now + 1.day
        schedule = IceCube::Schedule.new(start, end_time: start + 1.year)
        schedule.add_recurrence_rule IceCube::Rule.monthly.day_of_month(start.mday).count(1)
        schedule.to_ical
      end
    end
  end
end
