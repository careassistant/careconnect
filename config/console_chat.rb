require "factory_bot"
# Include FactoryBot methods
include FactoryBot::Syntax::Methods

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

Organization.last.switch! if Rails.env.development?

def conversation
  @conversation ||= Conversation::Record.last
end

def contact_messenger
  conversation.channel
end

def assistant
  conversation.agent.assistant
end

# Organization.first.switch!
#
# @agent     = Provider::OperationAgent.new
# @assistant = @agent.assistant
# @customers = nil
# def inspect_customer_records
#   @customers ||= Customer::Record.browse.order("RANDOM()").limit(3)
#   sep          = "------------------------\n"
#   puts [
#     "\n",
#     sep,
#     @customers.map(&:to_s).join("\n#{sep}\n"),
#     sep
#   ].flatten.join("\n")
# end

# INFO: Practitioner POC assistant ----------------------------
# @practitioner = Practitioner::Account.first
# @agent        = Practitioner::AdministratorAgent.new(practitioner: @practitioner)
# @assistant    = @agent.assistant
# ----------------------------
#
# INFO: POC supervisor agent
# ----------------------------
# @supervisor   = Practitioner::SupervisorAgent.new(practitioner: @practitioner)
# @assistant    = @supervisor.assistant
# ----------------------------
# @patients = nil
# def inspect_patient_records
#   @patients ||= Patient::Record.browse.order("RANDOM()").limit(3)
#   sep         = "------------------------\n"
#   puts [
#     "\n",
#     sep,
#     @patients.map(&:to_s).join("\n#{sep}\n"),
#     sep
#   ].flatten.join("\n")
# end
# ----------------------------

# @last_message_object_id = 0
# def chat(message)
#   return "set @assistant" if @assistant.blank?
#
#   @assistant.add_message_and_run! content: message
#   @assistant.messages.each do |message|
#     next if message.object_id < @last_message_object_id
#
#     ap format_message(message)
#     puts format_content(message)
#   end
#   @last_message_object_id = @assistant.messages.last.object_id
# end

def response
  @response
end

def reset_chat
  @chat = Assistant::ChatAI.create_agent(account: Account.first)
end

def resume_chat
  @chat = Assistant::ChatAI.find_or_create_by!(account: Account.first)
end

def chat_messages_tool_calls
  messages = @chat.all_messages.pluck(:created_at, :role, :content, :content_raw).map(&:compact)
  tool_calls = @chat.all_tool_calls.pluck(:created_at, :name, :arguments)
  (messages + tool_calls).sort_by(&:first)
end

def chat(message)
  # @chat = Customer::ChatAgent.create!(account: Account.first)
  # @chat = Provider::ChatAgent.create!(account: Account.first)
  # @chat = Provider::SubAgentTool::Agent.create!(account: Account.first)
  # @chat = Assistant::ChatAI.create!(account: Account.first)
  # @chat = Assistant::ChatAI.find(account: Account.first)
  @chat ||= Assistant::ChatAI.find_or_create_by!(account: Account.first)
  start_at = Time.current
  @response = @chat.ask(message)
  seconds = Time.current - start_at
  if @response.content.present?
    content = JSON.parse(@response.content)
    puts "\n#{content['message']}\n"
    puts "> #{content['status'].purple} #{seconds}"
  else
    puts "\n#{@response.content}\n#{seconds}"
  end
rescue RubyLLM::Error => e
  e.message
  binding.pry
rescue => e
  e.message
end

def ask = chat
