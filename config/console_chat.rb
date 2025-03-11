def format_message(message)
  [
    emoji: format_role(message.role),
    role: message.role,
  ]
end

def format_content(message)
  message.content.empty? ? message.tool_calls&.first.dig("function") : message.content.yellow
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

practitioner = Practitioner::Account.first
patient = Patient::Record.first
@assistant = AI::Agents::PractitionerSchedulerAgent.new(practitioner: practitioner, patient: patient).assistant

# FREQ=DAILY;BYDAY=MO,TU,WE,TH,FR
# FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;BYHOUR=9,10,11;BYMINUTE=0
# FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;BYHOUR=13,14,15,16;BYMINUTE=0
# FREQ=YEARLY;BYMONTH=12;BYMONTHDAY=25
# rrule = 'FREQ=DAILY;BYDAY=MO,TU,WE,TH,FR'
# icecube = IceCube::Schedule.new  { |s| s.add_recurrence_rule(IceCube::Rule.from_ical(rrule)) }
# icecube = IceCube::Schedule.new  { |s| s.add_recurrence_rule(IceCube::Rule.from_ical('FREQ=DAILY;BYHOUR=9,10,11;BYMINUTE=0')) }
# icecube = IceCube::Schedule.new  { |s| s.add_recurrence_rule(IceCube::Rule.from_ical('FREQ=YEARLY;BYMONTH=12;BYMONTHDAY=25')) }
# icecube = IceCube::Schedule.new  { |s| s.add_recurrence_rule(IceCube::Rule.hourly.hour_of_day(8)) }

def assistant
  @assistant
end

@last_message_object_id = 0
def chat(message)
  assistant.add_message_and_run! content: message
  assistant.messages.each do |message|
    next if message.object_id < @last_message_object_id
    ap format_message(message)
    puts format_content(message)
  end
  @last_message_object_id = assistant.messages.last.object_id
end
