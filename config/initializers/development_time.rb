if Rails.env.development? && Time.zone.now.hour >= 21
  # After 9pm: travel to 10am today so the app thinks it's morning
  Timecop.travel(Time.zone.today.at_beginning_of_day + 10.hours)
end
