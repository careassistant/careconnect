@practitioner = Practitioner::Account.first
@agent        = Practitioner::AdministratorAgent.new(practitioner: @practitioner)
@assistant    = @agent.assistant
puts Patient::Record.browse.map(&:to_s).join("\n\n")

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
chat 'whats my schedule for this week'
