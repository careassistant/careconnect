def format_message(message)
  {
    emoji: format_role(message.role),
    role: message.role,
    content: format_content(message)
  }
end

def format_content(message)
  message.content.empty? ? message.tool_calls&.first.dig("function") : message.content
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

practitioner = Practitioner::Record.first
patient = Patient::Record.first
@assistant = AI::Agents::ScheduleAgent.new(practitioner: practitioner, patient: patient).assistant

def assistant
  @assistant
end

@last_message_object_id = 0
def chat(message)
  assistant.add_message_and_run! content: message
  assistant.messages.each do |message|
    next if message.object_id < @last_message_object_id
    ap format_message(message)
  end
  @last_message_object_id = assistant.messages.last.object_id
end
