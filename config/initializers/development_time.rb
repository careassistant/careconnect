if Rails.env.development? && Time.zone.now.hour >= 21
  # After 9pm: travel to 9am today so the app thinks it's morning
  Timecop.travel(Time.zone.today.at_beginning_of_day + 9.hours)
end
