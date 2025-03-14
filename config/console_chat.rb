def format_message(message)
  [
    emoji: format_role(message.role),
    role: message.role
  ]
end

def format_content(message)
  message.content.empty? ? message.tool_calls&.first&.dig("function") : message.content.yellow
end

def format_role(role)
  case role
  when "user"
    "👤"
  when "assistant"
    "🤖"
  when "tool", "tool_result"
    "🛠️"
  else
    "❓"
  end
end

# ---------------------------------

# FREQ=DAILY;BYDAY=MO,TU,WE,TH,FR
# FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;BYHOUR=9,10,11;BYMINUTE=0
# FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;BYHOUR=13,14,15,16;BYMINUTE=0
# FREQ=YEARLY;BYMONTH=12;BYMONTHDAY=25
# rrule = 'FREQ=DAILY;BYDAY=MO,TU,WE,TH,FR'
# icecube = IceCube::Schedule.new  { |s| s.add_recurrence_rule(IceCube::Rule.from_ical(rrule)) }
# icecube = IceCube::Schedule.new  { |s| s.add_recurrence_rule(IceCube::Rule.from_ical('FREQ=DAILY;BYHOUR=9,10,11;BYMINUTE=0')) }
# icecube = IceCube::Schedule.new  { |s| s.add_recurrence_rule(IceCube::Rule.from_ical('FREQ=YEARLY;BYMONTH=12;BYMONTHDAY=25')) }
# icecube = IceCube::Schedule.new  { |s| s.add_recurrence_rule(IceCube::Rule.hourly.hour_of_day(8)) }

# datetime = Time.utc(2025, 8, 4, 7, 16)
# WorkingHours::Config.with_config(
#   holidays: [datetime.to_date],
#   holiday_hours: { datetime.to_date => { '07:00' => '11:00' } },
#   time_zone: 'UTC'
# ) { datetime.in_working_hours? }

# booked_event = practitioner.events.group_by(&:wday_sym).to_h do |wday, event_records|
#   [
#     wday,
#     event_records.map(&:hours).inject(&:merge)
#   ]
# end

# working_hours = practitioner.working_hours.config_working_hours
#
# working_hours[:wed]
# booked_event[:wed]

# ---------------------------------

# practitioner = Practitioner::Account.first
# patient = Patient::Record.first
# @assistant = AI::Agents::PatientBookingAgent.new(practitioner: practitioner, patient: patient).assistant

# @assistant = AI::Agents::PractitionerAdministratorAgent.new(practitioner: Practitioner::Account.first).assistant
# chat 'new patient record, qen empaces, 45, qen.empaces@example.com, madera grove estate maolos bulacan'

# NOTE: chat on creating new patient record
# @assistant = AI::Agents::PractitionerAdministratorAgent.new(practitioner: Practitioner::Account.first).assistant
# chat 'new patient record, qen empaces, 45, qen.empaces@example.com, madera grove estate maolos bulacan'
#
# NOTE: chat on searching patient record
# chat "find #{Patient::Record.first.code}"
# chat "find who's birthday is 1999 named boyer"
# chat "what is the current patient code"
# chat "find who's birthday is 1999 named evie"
# chat "find that was created last week"
# chat "select patient 3334"
# chat "patient ref code 3334"
# chat "patient ref code DPP4"
# chat 'show current patient record'
# chat "patient ref code DPP4"
# chat "update patient mobile number to 09471398986 and birthday nov 29 1980"
# chat "confirm update patient mobile number to 09471398986 and birthday nov 29 1980"
# chat "update patient name to dr voyer claude sr."
# chat "patient ref code 3334, update name to Foo Bar baz III"
# chat "update name to Dr. Foo Bar baz III on patient 3334"
# chat "update name to Dr. Foo Bar baz IV on patient DPP4"
# chat "update birthday to 1990 dec 1 on patient DPP4"
#
# patients = Patient::Record.browse.map(&:to_s).join("\n\n")

@last_message_object_id = 0
def chat(message)
  return "set @assistant" if @assistant.blank?

  @assistant.add_message_and_run! content: message
  @assistant.messages.each do |message|
    next if message.object_id < @last_message_object_id

    ap format_message(message)
    puts format_content(message)
  end
  @last_message_object_id = @assistant.messages.last.object_id
end
