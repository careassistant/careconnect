@practitioner = Practitioner::Account.first
@agent        = Practitioner::AdministratorAgent.new(practitioner: @practitioner)
@assistant    = @agent.assistant
puts Patient::Record.browse.map(&:to_s).join("\n\n")

# ---------------------------------
#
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
#
# ---------------------------------

# NOTE: chat on creating new patient record
chat "new patient record, qen empaces, 45, qen.empaces@example.com, madera grove estate maolos bulacan"

# NOTE: chat on searching patient record
chat "find #{Patient::Record.first.code}"
chat "find who's birthday is 1999 named boyer"
chat "what is the current patient code"
chat "find who's birthday is 1999 named evie"
chat "find that was created last week"
chat "select patient 3334"
chat "patient ref code 3334"
chat "patient ref code DPP4"
chat "show current patient record"
chat "patient ref code DPP4"
chat "update patient mobile number to 09471398986 and birthday nov 29 1980"
chat "confirm update patient mobile number to 09471398986 and birthday nov 29 1980"
chat "update patient name to dr voyer claude sr."
chat "patient ref code 3334, update name to Foo Bar baz III"
chat "update name to Dr. Foo Bar baz III on patient 3334"
chat "update name to Dr. Foo Bar baz IV on patient DPP4"
chat "update birthday to 1990 dec 1 on patient DPP4"

chat "what is the patient name for 2EEQ"
chat "schedule the patient tomorrow at 1pm"
chat "what is the birthday of patient kunde?"
chat "update patient birthday to 1980"
chat "yes update the patient KWWG"
chat "show me the patient information of stehr"
chat "schedule the patient tomorrow at 1pm"
chat "yes"
chat "show my upcoming events"
chat "does ruthan have an appointment next month?"
chat "patient 6VVK"
chat "how about for patient 2EEQ"
chat "does ruthann klocko have an appointment next month?"
chat "create an appointment for dee reilly on last monday of march 4pm"
chat "patient lourie witting"
chat "schedule the patient on last friday of march 8am"
chat "schedule patient Q556 next friday 1pm"
chat "show all calendar events last week"
chat "show all appointments last week"
chat "show all schedules last week"
chat "show all booked events last week"

chat "block wednesday this week"
chat "block next wednesday to friday"
chat "block tomorrow morning"
chat "update that event start time to 8am"

chat "show my schedules for tomorrow"
chat "update cleaning day start time to 8am"

chat "block tomorrow afternoon"
chat "whats my schedule for this week"

chat "list patients queue"
chat "queue patient adalberto murazik"

chat "queue customer roland terry"
chat "show available pro"
chat "show queue list"
chat "serve customer roland terry"
chat "serve customer roland terry to edmundo kuvalis"
chat "serve customer adolfo kohler"
chat "show waiting customers"
chat "show idle pros"
chat "show in session customers"
chat "settle customers"
chat "queue customer kitty"

chat "queue customer Chang Wunsch" # INFO: need an actual test queue_to_any_pros
chat "queue customer Chang Wunsch to Ricky Kessler" # INFO: need an actual test queue_to_pro
chat "queue customer Kitty Langworth to Ricky Kessler"
chat "queue customer Kitty to Liza Orn"

chat "show next available pros"

chat "end session lionel"

chat "queue customer qen empaces" # INFO: new customer
